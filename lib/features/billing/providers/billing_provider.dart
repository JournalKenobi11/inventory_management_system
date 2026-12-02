import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../customers/providers/customer_provider.dart';
import '../../parts/providers/part_provider.dart';
import '../../sync/sync.dart';
import '../models/invoice.dart';
import '../models/invoice_details.dart';
import '../models/service_part.dart';
import '../repositories/interfaces/invoice_repository.dart';
import '../repositories/interfaces/service_part_repository.dart';
import '../repositories/interfaces/service_repository.dart';
import '../repositories/sqlite/sqlite_invoice_repository.dart';
import '../repositories/sqlite/sqlite_service_part_repository.dart';
import '../repositories/sqlite/sqlite_service_repository.dart';
import '../services/billing_service.dart';

import '../models/customer_service_reminder.dart';
import '../models/labour_entry.dart';
import '../models/service.dart';

final serviceRepositoryProvider =
    Provider<ServiceRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);

  return SqliteServiceRepository(database);
});

final servicePartRepositoryProvider =
    Provider<ServicePartRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);

  return SqliteServicePartRepository(database);
});

final invoiceRepositoryProvider =
    Provider<InvoiceRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);

  return SqliteInvoiceRepository(database);
});

final billingServiceProvider =
    Provider<BillingService>((ref) {
  final syncRepo = ref.watch(syncRepositoryProvider);
  final syncService = ref.watch(syncServiceProvider);

  return BillingService(
    ref.watch(serviceRepositoryProvider),
    ref.watch(servicePartRepositoryProvider),
    ref.watch(invoiceRepositoryProvider),
    ref.watch(customerServiceProvider),
    ref.watch(partServiceProvider),
    ref.watch(transactionRunnerProvider),
    ({
      required String entityType,
      required String entityId,
      required String operation,
      required Map<String, dynamic> payload,
    }) async {
      await syncRepo.enqueueMutation(
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        payload: payload,
      );
      syncService.scheduleDebouncedSync();
    },
    ref.watch(featureGateServiceProvider),
  );
});

final billingControllerProvider =
    AsyncNotifierProvider<BillingController, Invoice?>(
  BillingController.new,
);

class BillingController
    extends AsyncNotifier<Invoice?> {
  @override
  Future<Invoice?> build() async {
    return null;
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
    state = const AsyncLoading<Invoice?>();

    try {
      final invoice = await ref
          .read(billingServiceProvider)
          .billService(
            customerId: customerId,
            problemDesc: problemDesc,
            labourCharge: labourCharge,
            labourEntries: labourEntries,
            serviceReport: serviceReport,
            partsUsed: partsUsed,
            existingServiceId: existingServiceId,
            advanceAmount: advanceAmount,
          );

      state = AsyncData<Invoice?>(invoice);
      ref.invalidate(pendingJobCardsProvider);
      ref.invalidate(customerPendingJobCardsProvider(customerId));

      return invoice;
    } catch (error, stackTrace) {
      state = AsyncError<Invoice?>(
        error,
        stackTrace,
      );

      rethrow;
    }
  }
}

final invoicesListProvider =
    FutureProvider.autoDispose<List<Invoice>>((ref) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getAllInvoices();
});

final invoiceDetailsProvider =
    FutureProvider.autoDispose.family<InvoiceDetails, String>((ref, invoiceId) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getInvoiceDetails(invoiceId);
});

final customerBillingHistoryProvider =
    FutureProvider.autoDispose.family<List<InvoiceDetails>, String>(
        (ref, customerId) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getCustomerBillingHistory(customerId);
});

final customerServiceRemindersProvider =
    FutureProvider.autoDispose<List<CustomerServiceReminder>>((ref) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getCustomerServiceReminders();
});

final customerReminderProvider =
    FutureProvider.autoDispose.family<CustomerServiceReminder?, String>(
        (ref, customerId) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getCustomerReminder(customerId);
});

class DateRangeKey {
  final DateTime start;
  final DateTime end;

  const DateRangeKey(this.start, this.end);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DateRangeKey &&
          runtimeType == other.runtimeType &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

final completedServicesInRangeProvider =
    FutureProvider.autoDispose.family<List<InvoiceDetails>, DateRangeKey>(
        (ref, key) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getInvoicesInDateRange(key.start, key.end);
});

final pendingJobCardsProvider =
    FutureProvider.autoDispose<List<Service>>((ref) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getPendingJobCards();
});

final customerPendingJobCardsProvider =
    FutureProvider.autoDispose.family<List<Service>, String>(
        (ref, customerId) async {
  final billingService = ref.watch(billingServiceProvider);
  return billingService.getPendingJobCardsByCustomer(customerId);
});

