import 'dart:convert';
import 'dart:math' as math;

import '../../../core/database/transaction_runner.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/fuzzy_text_matcher.dart';
import '../../../core/utils/id_generator.dart';
import '../../customers/customers.dart';
import '../../parts/parts.dart';
import '../models/customer_service_reminder.dart';
import '../models/invoice.dart';
import '../models/invoice_details.dart';
import '../models/labour_entry.dart';
import '../models/service.dart';
import '../models/service_part.dart';
import '../models/smart_bill_suggestions.dart';
import '../repositories/interfaces/invoice_repository.dart';
import '../repositories/interfaces/service_part_repository.dart';
import '../repositories/interfaces/service_repository.dart';

class BillingService {
  final ServiceRepository serviceRepository;
  final ServicePartRepository servicePartRepository;
  final InvoiceRepository invoiceRepository;
  final CustomerService customerService;
  final PartService partService;
  final TransactionRunner transactionRunner;
  final OutboxMutationRecorder? recordMutation;
  final FeatureGateService? featureGate;

  BillingService(
    this.serviceRepository,
    this.servicePartRepository,
    this.invoiceRepository,
    this.customerService,
    this.partService,
    this.transactionRunner, [
    this.recordMutation,
    this.featureGate,
  ]);

  Future<Service> createJobCard({
    required String customerId,
    required String problemDesc,
    double advanceAmount = 0.0,
    String? advancePaymentMode,
    String? advanceNotes,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanCustomerId = customerId.trim();
    final cleanProblemDesc = problemDesc.trim();

    if (cleanCustomerId.isEmpty) {
      throw ValidationException('Customer ID cannot be empty.');
    }
    if (cleanProblemDesc.isEmpty) {
      throw ValidationException('Problem description cannot be empty.');
    }
    if (advanceAmount < 0) {
      throw ValidationException('Advance amount cannot be negative.');
    }

    final customer = await customerService.getCustomer(cleanCustomerId);
    if (customer == null) {
      throw NotFoundException('Customer', cleanCustomerId);
    }

    final service = Service(
      id: IdGenerator.generate(),
      customerId: customer.id,
      problemDesc: cleanProblemDesc,
      labourCharge: 0.0,
      serviceDate: AppDateUtils.nowIso(),
      status: ServiceStatus.pending,
      advanceAmount: advanceAmount,
      advancePaymentMode: advancePaymentMode?.trim().isEmpty == true
          ? null
          : advancePaymentMode?.trim(),
      advanceNotes: advanceNotes?.trim().isEmpty == true
          ? null
          : advanceNotes?.trim(),
    );

    return serviceRepository.create(service);
  }

  Future<List<Service>> getPendingJobCards() {
    return serviceRepository.getPendingServices();
  }

  Future<List<Service>> getPendingJobCardsByCustomer(String customerId) {
    return serviceRepository.getPendingServicesByCustomerId(customerId);
  }

  Future<void> cancelJobCard(String serviceId) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final service = await serviceRepository.getById(serviceId);
    if (service == null) {
      throw NotFoundException('Service', serviceId);
    }
    if (!service.canCancel) {
      throw ValidationException(
        service.invoiceId != null
            ? 'Cannot cancel a service that has already been billed.'
            : 'Cannot cancel a job card in "${service.status.wireValue}" state.',
      );
    }
    await serviceRepository.updateStatus(serviceId, ServiceStatus.cancelled);
  }

  Future<Service> updateJobCard({
    required String serviceId,
    required String problemDesc,
    required double advanceAmount,
    String? advancePaymentMode,
    String? advanceNotes,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanProblemDesc = problemDesc.trim();
    if (cleanProblemDesc.isEmpty) {
      throw ValidationException('Problem description cannot be empty.');
    }
    if (advanceAmount < 0) {
      throw ValidationException('Advance amount cannot be negative.');
    }

    final service = await serviceRepository.getById(serviceId);
    if (service == null) {
      throw NotFoundException('Service', serviceId);
    }
    if (!service.canEditJobCard) {
      throw ValidationException(
        service.invoiceId != null
            ? 'Cannot edit a work order that has already been billed.'
            : 'Cannot edit a job card in "${service.status.wireValue}" state.',
      );
    }

    final updated = service.copyWith(
      problemDesc: cleanProblemDesc,
      advanceAmount: advanceAmount,
      advancePaymentMode: advanceAmount > 0
          ? (advancePaymentMode?.trim().isEmpty == true
              ? null
              : advancePaymentMode?.trim())
          : null,
      advanceNotes: advanceNotes?.trim().isEmpty == true
          ? null
          : advanceNotes?.trim(),
    );

    return serviceRepository.update(updated);
  }

  Future<Invoice> billService({
    required String customerId,
    required String problemDesc,
    double? labourCharge,
    List<LabourEntry>? labourEntries,
    String? serviceReport,
    required List<ServicePartInput> partsUsed,
    String? existingServiceId,
    double? advanceAmount,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanCustomerId = customerId.trim();
    final cleanProblemDesc = problemDesc.trim();
    final cleanServiceReport = serviceReport?.trim();

    double effectiveLabourCharge = labourCharge ?? 0.0;
    if (labourEntries != null && labourEntries.isNotEmpty) {
      effectiveLabourCharge = labourEntries.fold<double>(
        0.0,
        (sum, entry) => sum + entry.charge,
      );
    }

    if (cleanCustomerId.isEmpty) {
      throw ValidationException(
        'Customer ID cannot be empty.',
      );
    }

    if (effectiveLabourCharge < 0) {
      throw ValidationException(
        'Labour charge cannot be negative.',
      );
    }

    if (advanceAmount != null && advanceAmount < 0) {
      throw ValidationException(
        'Advance amount cannot be negative.',
      );
    }

    if (labourEntries != null) {
      for (final entry in labourEntries) {
        if (entry.charge < 0) {
          throw ValidationException(
            'Labour service charge cannot be negative.',
          );
        }
        if (entry.cost < 0) {
          throw ValidationException(
            'Outsourced work cost cannot be negative.',
          );
        }
      }
    }

    final normalizedParts = _normalizeParts(partsUsed);

    return transactionRunner.run(() async {
      // ------------------------------------------------------------
      // 1. Verify customer
      // ------------------------------------------------------------

      final Customer? customer =
          await customerService.getCustomer(
        cleanCustomerId,
      );

      if (customer == null) {
        throw NotFoundException(
          'Customer',
          cleanCustomerId,
        );
      }

      // ------------------------------------------------------------
      // 2. Validate ALL requested stock BEFORE writing anything
      // ------------------------------------------------------------

      final resolvedParts = <_ResolvedPart>[];

      for (final input in normalizedParts) {
        final Part? part =
            await partService.getPartById(
          input.partId,
        );

        if (part == null) {
          throw NotFoundException(
            'Part',
            input.partId,
          );
        }

        if (part.currentStock < input.quantity) {
          throw InsufficientStockException(
            part.partName,
          );
        }

        resolvedParts.add(
          _ResolvedPart(
            input: input,
            part: part,
          ),
        );
      }

      // ------------------------------------------------------------
      // 3. Create or resolve existing service
      // ------------------------------------------------------------

      String serviceId;
      double effectiveAdvance = 0.0;

      if (existingServiceId != null) {
        final existingService =
            await serviceRepository.getById(existingServiceId);
        if (existingService == null) {
          throw NotFoundException('Service', existingServiceId);
        }
        if (!existingService.canBill) {
          throw ValidationException(
            existingService.invoiceId != null
                ? 'This job card has already been billed.'
                : 'Cannot bill a job card in "${existingService.status.wireValue}" state.',
          );
        }
        serviceId = existingService.id;
        effectiveAdvance = advanceAmount ?? existingService.advanceAmount;

        final updatedService = existingService.copyWith(
          problemDesc: cleanProblemDesc.isEmpty ? null : cleanProblemDesc,
          labourCharge: effectiveLabourCharge,
          serviceReport: cleanServiceReport == null || cleanServiceReport.isEmpty
              ? null
              : cleanServiceReport,
          labourEntriesJson: labourEntries != null && labourEntries.isNotEmpty
              ? jsonEncode(labourEntries.map((e) => e.toJson()).toList())
              : null,
          status: ServiceStatus.completed,
          advanceAmount: effectiveAdvance,
        );
        await serviceRepository.update(updatedService);
      } else {
        serviceId = IdGenerator.generate();
        effectiveAdvance = advanceAmount ?? 0.0;

        final service = Service(
          id: serviceId,
          customerId: customer.id,
          problemDesc: cleanProblemDesc.isEmpty ? null : cleanProblemDesc,
          labourCharge: effectiveLabourCharge,
          serviceDate: AppDateUtils.nowIso(),
          serviceReport: cleanServiceReport == null || cleanServiceReport.isEmpty
              ? null
              : cleanServiceReport,
          labourEntriesJson: labourEntries != null && labourEntries.isNotEmpty
              ? jsonEncode(labourEntries.map((e) => e.toJson()).toList())
              : null,
          status: ServiceStatus.completed,
          advanceAmount: effectiveAdvance,
        );

        await serviceRepository.create(service);
      }

      // ------------------------------------------------------------
      // 4. Create service-part rows
      //
      // priceEach is deliberately copied from the current selling
      // price. This is the historical price snapshot.
      // purchasePriceEach is snapshotted for frozen COGS.
      // ------------------------------------------------------------

      double partsTotal = 0;

      for (final resolved in resolvedParts) {
        final servicePart = ServicePart(
          id: IdGenerator.generate(),
          serviceId: serviceId,
          partId: resolved.part.id,
          quantity: resolved.input.quantity,
          priceEach: resolved.part.sellingPrice,
          purchasePriceEach: resolved.part.purchasePrice,
        );

        await servicePartRepository.create(
          servicePart,
        );

        partsTotal +=
            resolved.input.quantity *
                resolved.part.sellingPrice;
      }

      // ------------------------------------------------------------
      // 5. Calculate invoice total
      // ------------------------------------------------------------

      final totalAmount =
          partsTotal + effectiveLabourCharge;

      // ------------------------------------------------------------
      // 6. Generate sequential invoice number
      // ------------------------------------------------------------

      final invoiceNumber =
          await invoiceRepository.nextInvoiceNumber();

      final invoice = Invoice(
        id: IdGenerator.generate(),
        invoiceNumber: invoiceNumber,
        serviceId: serviceId,
        totalAmount: totalAmount,
        createdDate: AppDateUtils.nowIso(),
        advanceAmount: effectiveAdvance,
      );

      final createdInvoice =
          await invoiceRepository.create(invoice);

      // ------------------------------------------------------------
      // 7. Deduct stock with movement ledger entry
      // ------------------------------------------------------------

      for (final resolved in resolvedParts) {
        await partService.adjustStock(
          resolved.part.id,
          -resolved.input.quantity,
          movementType: 'bill',
          referenceId: createdInvoice.id,
          notes: 'Invoice #$invoiceNumber',
        );
      }

      // ------------------------------------------------------------
      // 8. Link invoice back to service & record atomic outbox bundle
      // ------------------------------------------------------------

      await serviceRepository.linkInvoice(
        serviceId,
        createdInvoice.id,
      );

      if (recordMutation != null) {
        final finalService = await serviceRepository.getById(serviceId);
        final createdParts = await servicePartRepository.getByServiceId(serviceId);
        await recordMutation!(
          entityType: 'bill_bundle',
          entityId: createdInvoice.id,
          operation: 'BILL_CREATED',
          payload: {
            if (finalService != null) 'service': finalService.toJson(),
            'invoice': createdInvoice.toJson(),
            'serviceParts': createdParts.map((sp) => sp.toJson()).toList(),
          },
        );
      }

      return createdInvoice;
    });
  }

  Future<InvoiceDetails> editBill({
    required String invoiceId,
    required String customerId,
    required String problemDesc,
    double? labourCharge,
    List<LabourEntry>? labourEntries,
    String? serviceReport,
    required List<ServicePartInput> partsUsed,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanCustomerId = customerId.trim();
    final cleanProblemDesc = problemDesc.trim();
    final cleanServiceReport = serviceReport?.trim();

    double effectiveLabourCharge = labourCharge ?? 0.0;
    if (labourEntries != null && labourEntries.isNotEmpty) {
      effectiveLabourCharge = labourEntries.fold<double>(
        0.0,
        (sum, entry) => sum + entry.charge,
      );
    }

    if (cleanCustomerId.isEmpty) {
      throw ValidationException('Customer ID cannot be empty.');
    }

    if (effectiveLabourCharge < 0) {
      throw ValidationException('Labour charge cannot be negative.');
    }

    if (labourEntries != null) {
      for (final entry in labourEntries) {
        if (entry.charge < 0) {
          throw ValidationException(
            'Labour service charge cannot be negative.',
          );
        }
        if (entry.cost < 0) {
          throw ValidationException(
            'Outsourced work cost cannot be negative.',
          );
        }
      }
    }

    final invoice = await invoiceRepository.getById(invoiceId);
    if (invoice == null) {
      throw NotFoundException('Invoice', invoiceId);
    }

    final service = await serviceRepository.getById(invoice.serviceId);
    if (service == null) {
      throw NotFoundException('Service', invoice.serviceId);
    }
    if (!service.canEditBill) {
      throw ValidationException(
        'Cannot edit bill for service in "${service.status.wireValue}" state.',
      );
    }

    final Customer? customer =
        await customerService.getCustomer(cleanCustomerId);
    if (customer == null) {
      throw NotFoundException('Customer', cleanCustomerId);
    }

    final normalizedNewParts = _normalizeParts(partsUsed);

    return transactionRunner.run(() async {
      // 1. Restore previous stock for existing parts on this bill
      final oldServiceParts =
          await servicePartRepository.getByServiceId(service.id);
      for (final sp in oldServiceParts) {
        await partService.adjustStock(
          sp.partId,
          sp.quantity,
          movementType: 'bill_edit_restore',
          referenceId: invoice.id,
          notes: 'Restored stock for bill edit (Invoice #${invoice.invoiceNumber})',
        );
      }

      // 2. Validate all new parts against restored stock
      final resolvedParts = <_ResolvedPart>[];
      for (final input in normalizedNewParts) {
        final Part? part = await partService.getPartById(input.partId);
        if (part == null) {
          throw NotFoundException('Part', input.partId);
        }
        if (part.currentStock < input.quantity) {
          throw InsufficientStockException(
            part.partName,
            partId: input.partId,
            requested: input.quantity,
            available: part.currentStock,
          );
        }
        resolvedParts.add(_ResolvedPart(input: input, part: part));
      }

      // 3. Deduct stock for new parts
      for (final resolved in resolvedParts) {
        await partService.adjustStock(
          resolved.part.id,
          -resolved.input.quantity,
          movementType: 'bill',
          referenceId: invoice.id,
          notes: 'Invoice #${invoice.invoiceNumber}',
        );
      }

      // 4. Delete old service parts and insert new ones
      await servicePartRepository.deleteByServiceId(service.id);

      double partsTotal = 0.0;
      final lineItems = <InvoiceLineItem>[];

      for (final resolved in resolvedParts) {
        final lineTotal =
            resolved.input.quantity * resolved.part.sellingPrice;
        final servicePart = ServicePart(
          id: IdGenerator.generate(),
          serviceId: service.id,
          partId: resolved.part.id,
          quantity: resolved.input.quantity,
          priceEach: resolved.part.sellingPrice,
          purchasePriceEach: resolved.part.purchasePrice,
        );
        await servicePartRepository.create(servicePart);
        partsTotal += lineTotal;
        lineItems.add(
          InvoiceLineItem(
            partId: resolved.part.id,
            partName: resolved.part.partName,
            partNumber: resolved.part.partNumber,
            quantity: resolved.input.quantity,
            priceEach: resolved.part.sellingPrice,
            lineTotal: lineTotal,
          ),
        );
      }

      // 5. Update service job
      final updatedService = service.copyWith(
        customerId: cleanCustomerId,
        problemDesc: cleanProblemDesc.isEmpty ? null : cleanProblemDesc,
        labourCharge: effectiveLabourCharge,
        serviceReport: cleanServiceReport == null || cleanServiceReport.isEmpty
            ? null
            : cleanServiceReport,
        labourEntriesJson: labourEntries != null && labourEntries.isNotEmpty
            ? jsonEncode(labourEntries.map((e) => e.toJson()).toList())
            : null,
      );
      await serviceRepository.update(updatedService);

      // 6. Recalculate invoice total and update invoice
      final newTotalAmount = partsTotal + effectiveLabourCharge;
      final updatedInvoice = invoice.copyWith(
        totalAmount: newTotalAmount,
      );
      await invoiceRepository.update(updatedInvoice);

      if (recordMutation != null) {
        final replacementParts =
            await servicePartRepository.getByServiceId(service.id);
        await recordMutation!(
          entityType: 'bill_bundle',
          entityId: updatedInvoice.id,
          operation: 'BILL_UPDATED',
          payload: {
            'service': updatedService.toJson(),
            'invoice': updatedInvoice.toJson(),
            'serviceParts':
                replacementParts.map((sp) => sp.toJson()).toList(),
          },
        );
      }

      return InvoiceDetails(
        invoice: updatedInvoice,
        service: updatedService,
        customer: customer,
        items: lineItems,
        labourCharge: effectiveLabourCharge,
        totalAmount: newTotalAmount,
      );
    });
  }

  Future<Service?> getServiceById(
    String id,
  ) {
    return serviceRepository.getById(id);
  }

  Future<List<Service>> getAllServices() {
    return serviceRepository.getAll();
  }

  Future<List<Service>> getServicesByCustomerId(
    String customerId,
  ) {
    return serviceRepository.getByCustomerId(
      customerId,
    );
  }

  Future<List<ServicePart>> getServiceParts(
    String serviceId,
  ) {
    return servicePartRepository.getByServiceId(
      serviceId,
    );
  }

  Future<Invoice?> getInvoiceById(
    String id,
  ) {
    return invoiceRepository.getById(id);
  }

  Future<Invoice?> getInvoiceByNumber(
    int invoiceNumber,
  ) {
    return invoiceRepository.getByInvoiceNumber(
      invoiceNumber,
    );
  }

  Future<List<Invoice>> getAllInvoices() {
    return invoiceRepository.getAll();
  }

  Future<InvoiceDetails> getInvoiceDetails(String invoiceId) async {
    final invoice = await invoiceRepository.getById(invoiceId);
    if (invoice == null) {
      throw NotFoundException('Invoice', invoiceId);
    }
    return getInvoiceDetailsByInvoice(invoice);
  }

  Future<InvoiceDetails> getInvoiceDetailsByInvoice(Invoice invoice) async {
    final service = await serviceRepository.getById(invoice.serviceId);
    if (service == null) {
      throw NotFoundException('Service', invoice.serviceId);
    }
    if (!service.canEditBill) {
      throw ValidationException(
        'Cannot edit bill for service in "${service.status.wireValue}" state.',
      );
    }

    final customer = await customerService.getCustomer(service.customerId);
    if (customer == null) {
      throw NotFoundException('Customer', service.customerId);
    }

    final serviceParts =
        await servicePartRepository.getByServiceId(service.id);
    final items = <InvoiceLineItem>[];

    for (final sp in serviceParts) {
      final part = await partService.getPartById(sp.partId);
      final fallbackName =
          sp.partId.length > 6 ? sp.partId.substring(0, 6) : sp.partId;
      items.add(
        InvoiceLineItem(
          partId: sp.partId,
          partName: part?.partName ?? 'Part $fallbackName',
          partNumber: part?.partNumber,
          quantity: sp.quantity,
          priceEach: sp.priceEach,
          lineTotal: sp.lineTotal,
        ),
      );
    }

    return InvoiceDetails(
      invoice: invoice,
      service: service,
      customer: customer,
      items: items,
      labourCharge: service.labourCharge,
      totalAmount: invoice.totalAmount,
    );
  }

  Future<List<InvoiceDetails>> getCustomerBillingHistory(
    String customerId,
  ) async {
    final customer = await customerService.getCustomer(customerId);
    if (customer == null) {
      throw NotFoundException('Customer', customerId);
    }

    final services =
        await serviceRepository.getByCustomerId(customerId);

    // Sort newest service date first
    services.sort((a, b) => b.serviceDate.compareTo(a.serviceDate));

    final history = <InvoiceDetails>[];

    for (final service in services) {
      Invoice? invoice;
      if (service.invoiceId != null) {
        invoice = await invoiceRepository.getById(service.invoiceId!);
      }
      if (invoice == null) {
        final allInvoices = await invoiceRepository.getAll();
        for (final inv in allInvoices) {
          if (inv.serviceId == service.id) {
            invoice = inv;
            break;
          }
        }
      }

      if (invoice == null) {
        continue;
      }

      final serviceParts =
          await servicePartRepository.getByServiceId(service.id);
      final items = <InvoiceLineItem>[];

      for (final sp in serviceParts) {
        final part = await partService.getPartById(sp.partId);
        final fallbackName =
            sp.partId.length > 6 ? sp.partId.substring(0, 6) : sp.partId;
        items.add(
          InvoiceLineItem(
            partId: sp.partId,
            partName: part?.partName ?? 'Part $fallbackName',
            partNumber: part?.partNumber,
            quantity: sp.quantity,
            priceEach: sp.priceEach, // Historical snapshot price!
            lineTotal: sp.lineTotal,
          ),
        );
      }

      history.add(
        InvoiceDetails(
          invoice: invoice,
          service: service,
          customer: customer,
          items: items,
          labourCharge: service.labourCharge,
          totalAmount: invoice.totalAmount,
        ),
      );
    }

    return history;
  }

  Future<List<InvoiceDetails>> getInvoicesInDateRange(
    DateTime start,
    DateTime end,
  ) async {
    final allInvoices = await invoiceRepository.getAll();
    final startDateOnly = DateTime(start.year, start.month, start.day);
    final endDateOnly =
        DateTime(end.year, end.month, end.day, 23, 59, 59, 999);

    final inRangeInvoices = allInvoices.where((inv) {
      final date = DateTime.tryParse(inv.createdDate);
      if (date == null) return false;
      return !date.isBefore(startDateOnly) && !date.isAfter(endDateOnly);
    }).toList();

    inRangeInvoices.sort((a, b) => b.createdDate.compareTo(a.createdDate));

    final detailsList = <InvoiceDetails>[];
    for (final inv in inRangeInvoices) {
      try {
        final details = await getInvoiceDetails(inv.id);
        detailsList.add(details);
      } catch (_) {}
    }

    return detailsList;
  }

  List<ServicePartInput> _normalizeParts(
    List<ServicePartInput> partsUsed,
  ) {
    final quantities = <String, int>{};

    for (final input in partsUsed) {
      final partId = input.partId.trim();

      if (partId.isEmpty) {
        throw ValidationException(
          'Part ID cannot be empty.',
        );
      }

      if (input.quantity <= 0) {
        throw ValidationException(
          'Part quantity must be greater than zero.',
        );
      }

      quantities[partId] =
          (quantities[partId] ?? 0) +
              input.quantity;
    }

    return quantities.entries
        .map(
          (entry) => ServicePartInput(
            partId: entry.key,
            quantity: entry.value,
          ),
        )
        .toList();
  }

  Future<List<CustomerServiceReminder>> getCustomerServiceReminders({
    DateTime? referenceDate,
  }) async {
    final now = referenceDate ?? DateTime.now();
    final allServices = await serviceRepository.getAll();
    final allCustomers = await customerService.getCustomers();

    final customerById = <String, Customer>{
      for (final c in allCustomers) c.id: c,
    };

    final latestServiceByCustomer = <String, Service>{};
    for (final service in allServices) {
      final existing = latestServiceByCustomer[service.customerId];
      if (existing == null ||
          service.serviceDate.compareTo(existing.serviceDate) > 0) {
        latestServiceByCustomer[service.customerId] = service;
      }
    }

    final reminders = <CustomerServiceReminder>[];
    for (final entry in latestServiceByCustomer.entries) {
      final customer = customerById[entry.key];
      if (customer == null) continue;

      final lastService = entry.value;
      DateTime lastDate;
      try {
        lastDate = DateTime.parse(lastService.serviceDate);
      } catch (_) {
        continue;
      }

      final reminder = CustomerServiceReminder.fromLastService(
        customer: customer,
        lastServiceDate: lastDate,
        referenceDate: now,
        lastProblemDesc: lastService.problemDesc,
        lastServiceReport: lastService.serviceReport,
      );

      reminders.add(reminder);
    }

    reminders.sort((a, b) {
      if (a.isDue && !b.isDue) return -1;
      if (!a.isDue && b.isDue) return 1;
      if (a.isDue && b.isDue) {
        return b.daysOverdue.compareTo(a.daysOverdue);
      }
      return a.daysRemaining.compareTo(b.daysRemaining);
    });

    return reminders;
  }

  Future<CustomerServiceReminder?> getCustomerReminder(
    String customerId, {
    DateTime? referenceDate,
  }) async {
    final customer = await customerService.getCustomer(customerId);
    if (customer == null) return null;

    final customerServices =
        await serviceRepository.getByCustomerId(customerId);
    if (customerServices.isEmpty) return null;

    final latestService = customerServices.first;
    DateTime lastDate;
    try {
      lastDate = DateTime.parse(latestService.serviceDate);
    } catch (_) {
      return null;
    }

    return CustomerServiceReminder.fromLastService(
      customer: customer,
      lastServiceDate: lastDate,
      referenceDate: referenceDate,
      lastProblemDesc: latestService.problemDesc,
      lastServiceReport: latestService.serviceReport,
    );
  }

  /// Recommends parts ("What usually goes with this?") and typical labour charges
  /// based on selected parts co-occurrence, customer vehicle, and job description.
  Future<SmartBillSuggestions> getSmartBillSuggestions({
    Customer? customer,
    String? problemDesc,
    List<String> selectedPartIds = const [],
    List<String> existingLabourDescriptions = const [],
    List<Part>? availableParts,
    int maxPartSuggestions = 5,
    int maxLabourSuggestions = 3,
  }) async {
    final cleanVehicle = customer?.vehicleName?.trim() ?? '';
    final cleanProblem = problemDesc?.trim() ?? '';
    final selectedSet = selectedPartIds.where((id) => id.isNotEmpty).toSet();

    if (cleanVehicle.isEmpty && cleanProblem.isEmpty && selectedSet.isEmpty) {
      return const SmartBillSuggestions.empty();
    }

    final allParts = availableParts ?? await partService.getAllParts();
    final partById = <String, Part>{for (final p in allParts) p.id: p};

    final allServices = await serviceRepository.getAll();
    final completedServices =
        allServices.where((s) => s.isCompleted).toList(growable: false);
    if (completedServices.isEmpty) {
      return const SmartBillSuggestions.empty();
    }

    final allServiceParts = await servicePartRepository.getAll();
    final partsPerService = <String, Set<String>>{};
    for (final sp in allServiceParts) {
      partsPerService.putIfAbsent(sp.serviceId, () => <String>{}).add(sp.partId);
    }

    final completedServiceIds = {for (final s in completedServices) s.id};
    final partDocFreq = <String, int>{};
    var servicesWithPartsCount = 0;
    for (final entry in partsPerService.entries) {
      if (!completedServiceIds.contains(entry.key) || entry.value.isEmpty) {
        continue;
      }
      servicesWithPartsCount++;
      for (final pid in entry.value) {
        partDocFreq[pid] = (partDocFreq[pid] ?? 0) + 1;
      }
    }

    final customerVehicleById = <String, String>{};
    if (cleanVehicle.isNotEmpty) {
      final customers = await customerService.getCustomers();
      for (final c in customers) {
        final v = c.vehicleName?.trim();
        if (v != null && v.isNotEmpty) {
          customerVehicleById[c.id] = v;
        }
      }
    }

    final partScores = <String, double>{};
    final partTopSignal = <String, ({double weight, String reason})>{};

    void addPartSignal(String partId, double weight, String reason) {
      if (selectedSet.contains(partId)) return;
      final candidate = partById[partId];
      if (candidate == null || candidate.currentStock <= 0) return;

      partScores[partId] = (partScores[partId] ?? 0.0) + weight;
      final prev = partTopSignal[partId];
      if (prev == null || weight > prev.weight) {
        partTopSignal[partId] = (weight: weight, reason: reason);
      }
    }

    // 1. Co-occurrence lift with currently selected parts.
    if (selectedSet.isNotEmpty && servicesWithPartsCount > 0) {
      for (final selectedId in selectedSet) {
        final selectedFreq = partDocFreq[selectedId] ?? 0;
        if (selectedFreq == 0) continue;

        final coCounts = <String, int>{};
        for (final entry in partsPerService.entries) {
          if (!completedServiceIds.contains(entry.key)) continue;
          if (!entry.value.contains(selectedId)) continue;
          for (final pid in entry.value) {
            if (!selectedSet.contains(pid)) {
              coCounts[pid] = (coCounts[pid] ?? 0) + 1;
            }
          }
        }

        final selectedName = partById[selectedId]?.partName ?? 'selected part';
        for (final coEntry in coCounts.entries) {
          final candFreq = partDocFreq[coEntry.key] ?? 1;
          final confidence = coEntry.value / selectedFreq;
          final baseline = candFreq / servicesWithPartsCount;
          final lift = baseline > 0
              ? (confidence / baseline).clamp(0.5, 4.0)
              : 1.0;
          final weight =
              confidence * lift * math.log(1.0 + coEntry.value) * 2.5;
          addPartSignal(
            coEntry.key,
            weight,
            'Often billed with $selectedName',
          );
        }
      }
    }

    // 2. Vehicle + Problem description affinity for parts and labour charges.
    final labourBuckets = <String, _LabourSuggestionAccumulator>{};
    final existingLabourSet = existingLabourDescriptions
        .map((d) => d.trim().toLowerCase())
        .where((d) => d.isNotEmpty)
        .toSet();

    for (final service in completedServices) {
      var vehicleSim = 0.0;
      if (cleanVehicle.isNotEmpty) {
        final pastVehicle = customerVehicleById[service.customerId];
        if (pastVehicle != null) {
          vehicleSim = FuzzyTextMatcher.phraseSimilarity(
            cleanVehicle,
            pastVehicle,
          );
        }
      }

      var problemSim = 0.0;
      if (cleanProblem.isNotEmpty &&
          service.problemDesc != null &&
          service.problemDesc!.trim().isNotEmpty) {
        problemSim = FuzzyTextMatcher.phraseSimilarity(
          cleanProblem,
          service.problemDesc!,
        );
      }

      final hasVehicleSignal = vehicleSim >= 0.45;
      final hasProblemSignal = problemSim >= 0.30;
      if (!hasVehicleSignal && !hasProblemSignal) continue;

      final servicePartIds = partsPerService[service.id] ?? const <String>{};
      for (final pid in servicePartIds) {
        if (hasProblemSignal) {
          addPartSignal(pid, problemSim * 2.2, 'Common for similar jobs');
        }
        if (hasVehicleSignal) {
          addPartSignal(
            pid,
            vehicleSim * 1.5,
            'Popular for $cleanVehicle',
          );
        }
      }

      final labourWeight =
          (hasProblemSignal ? problemSim * 2.0 : 0.0) +
          (hasVehicleSignal ? vehicleSim * 1.4 : 0.0);
      final labourReason = hasProblemSignal
          ? 'Typical for similar jobs'
          : 'Common for $cleanVehicle';

      for (final entry in service.inHouseLabourEntries) {
        final cleanDesc = entry.description.trim();
        final normDesc = cleanDesc.toLowerCase();
        if (cleanDesc.isEmpty ||
            entry.charge <= 0 ||
            existingLabourSet.contains(normDesc)) {
          continue;
        }
        final bucket = labourBuckets.putIfAbsent(
          normDesc,
          () => _LabourSuggestionAccumulator(displayName: cleanDesc),
        );
        bucket.score += labourWeight;
        bucket.charges.add(entry.charge);
        if (labourWeight > bucket.bestSignalWeight) {
          bucket.bestSignalWeight = labourWeight;
          bucket.bestReason = labourReason;
        }
      }
    }

    final rankedParts = partScores.entries
        .map((e) => PartSuggestion(
              part: partById[e.key]!,
              score: e.value,
              reason: partTopSignal[e.key]!.reason,
            ))
        .toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    final rankedLabour = labourBuckets.values.map((bucket) {
      final sortedCharges = List<double>.from(bucket.charges)..sort();
      final mid = sortedCharges.length ~/ 2;
      final medianCharge = sortedCharges.length.isOdd
          ? sortedCharges[mid]
          : (sortedCharges[mid - 1] + sortedCharges[mid]) / 2.0;

      return (
        score: bucket.score,
        suggestion: LabourSuggestion(
          description: bucket.displayName,
          suggestedCharge: medianCharge,
          occurrences: bucket.charges.length,
          reason: bucket.bestReason,
        ),
      );
    }).toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    return SmartBillSuggestions(
      parts: rankedParts.take(maxPartSuggestions).toList(growable: false),
      labour: rankedLabour
          .take(maxLabourSuggestions)
          .map((e) => e.suggestion)
          .toList(growable: false),
    );
  }
}

class _LabourSuggestionAccumulator {
  final String displayName;
  double score = 0.0;
  double bestSignalWeight = 0.0;
  String bestReason = 'Common service charge';
  final List<double> charges = [];

  _LabourSuggestionAccumulator({required this.displayName});
}

class _ResolvedPart {
  final ServicePartInput input;
  final Part part;

  const _ResolvedPart({
    required this.input,
    required this.part,
  });
}