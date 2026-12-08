import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_drawer_button.dart';

import '../../customers/models/customer.dart';
import '../../customers/providers/customer_provider.dart';
import '../../parts/models/part.dart';
import '../../parts/providers/part_provider.dart';
import '../models/invoice_details.dart';
import '../models/labour_entry.dart';
import '../models/service.dart';
import '../models/service_part.dart';
import '../models/smart_bill_suggestions.dart';
import '../providers/billing_provider.dart';
import 'invoice_overview_screen.dart';

class BillingScreen extends ConsumerStatefulWidget {
  final InvoiceDetails? existingInvoiceDetails;
  final Service? existingPendingJob;
  final Customer? initialCustomer;

  const BillingScreen({
    super.key,
    this.existingInvoiceDetails,
    this.existingPendingJob,
    this.initialCustomer,
  });

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  Customer? _selectedCustomer;

  final _problemController = TextEditingController();
  final _serviceReportController = TextEditingController();
  final _advanceController = TextEditingController();

  bool _includeLabour = false;
  final List<_LabourInputItem> _labourItems = [];
  bool _includeOutsourced = false;
  final List<_OutsourcedInputItem> _outsourcedItems = [];

  final List<_SelectedPart> _selectedParts = [];
  SmartBillSuggestions _smartSuggestions = const SmartBillSuggestions.empty();
  Timer? _suggestionDebounce;
  int _suggestionRequestSeq = 0;

  BillingMode get _billingMode {
    if (widget.existingInvoiceDetails != null) return BillingMode.editInvoice;
    if (widget.existingPendingJob != null) return BillingMode.convertJobCard;
    return BillingMode.newBill;
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialCustomer != null) {
      _selectedCustomer = widget.initialCustomer;
    }
    if (widget.existingPendingJob != null) {
      _initExistingPendingJob(widget.existingPendingJob!);
    }
    if (widget.existingInvoiceDetails != null) {
      _initExistingInvoice(widget.existingInvoiceDetails!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshSmartSuggestions();
      }
    });
  }

  void _initExistingPendingJob(Service job) {
    _problemController.text = job.problemDesc ?? '';
    if (job.advanceAmount > 0) {
      _advanceController.text = job.advanceAmount.toStringAsFixed(0);
    }
  }

  void _initExistingInvoice(InvoiceDetails details) {
    _selectedCustomer = details.customer;
    _problemController.text = details.service.problemDesc ?? '';
    _serviceReportController.text = details.service.serviceReport ?? '';

    final inHouse = details.service.inHouseLabourEntries;
    final outsourced = details.service.outsourcedWorkEntries;
    if (inHouse.isNotEmpty || (outsourced.isEmpty && details.labourCharge > 0)) {
      _includeLabour = true;
      if (inHouse.isNotEmpty) {
        for (final entry in inHouse) {
          _labourItems.add(_LabourInputItem(
            description: entry.description,
            charge: entry.charge.toStringAsFixed(2),
          ));
        }
      } else if (details.labourCharge > 0) {
        _labourItems.add(_LabourInputItem(
          description: 'Labour / Service Charge',
          charge: details.labourCharge.toStringAsFixed(2),
        ));
      }
    }
    if (outsourced.isNotEmpty) {
      _includeOutsourced = true;
      for (final entry in outsourced) {
        _outsourcedItems.add(_OutsourcedInputItem(
          description: entry.description,
          vendorName: entry.vendorName ?? '',
          cost: entry.cost > 0 ? entry.cost.toStringAsFixed(2) : '',
          charge: entry.charge.toStringAsFixed(2),
        ));
      }
    }

    for (final item in details.items) {
      final part = Part(
        id: item.partId,
        partNumber: item.partNumber ?? '',
        partName: item.partName,
        category: null,
        purchasePrice: 0.0,
        sellingPrice: item.priceEach,
        currentStock: item.quantity,
        lowStockThreshold: 5,
      );
      _selectedParts.add(_SelectedPart(part: part, quantity: item.quantity));
    }

    _loadRealStockForEditing();
  }

  Future<void> _loadRealStockForEditing() async {
    try {
      final partService = ref.read(partServiceProvider);
      final updatedList = <_SelectedPart>[];
      for (final sp in _selectedParts) {
        final realPart = await partService.getPartById(sp.part.id);
        if (realPart != null) {
          final availableStock = realPart.currentStock + sp.quantity;
          updatedList.add(_SelectedPart(
            part: realPart.copyWith(
              sellingPrice: sp.part.sellingPrice,
              currentStock: availableStock,
            ),
            quantity: sp.quantity,
          ));
        } else {
          updatedList.add(sp);
        }
      }
      if (mounted) {
        setState(() {
          _selectedParts.clear();
          _selectedParts.addAll(updatedList);
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _suggestionDebounce?.cancel();
    _problemController.dispose();
    _serviceReportController.dispose();
    _advanceController.dispose();
    for (final item in _labourItems) {
      item.dispose();
    }
    for (final item in _outsourcedItems) {
      item.dispose();
    }
    super.dispose();
  }

  double get _labourCharge {
    if (!_includeLabour) return 0.0;
    return _labourItems.fold(0.0, (sum, item) => sum + item.amount);
  }

  double get _outsourcedChargeTotal {
    if (!_includeOutsourced) return 0.0;
    return _outsourcedItems.fold(0.0, (sum, item) => sum + item.chargeAmount);
  }

  double get _outsourcedCostTotal {
    if (!_includeOutsourced) return 0.0;
    return _outsourcedItems.fold(0.0, (sum, item) => sum + item.costAmount);
  }

  double get _partsTotal {
    double total = 0;

    for (final item in _selectedParts) {
      total += item.part.sellingPrice * item.quantity;
    }

    return total;
  }

  double get _grandTotal {
    return _partsTotal + _labourCharge + _outsourcedChargeTotal;
  }

  double get _advanceAmount {
    return double.tryParse(_advanceController.text.trim()) ?? 0.0;
  }

  double get _balanceDue {
    return (_grandTotal - _advanceAmount).clamp(0.0, double.infinity);
  }

  void _toggleIncludeLabour(bool value) {
    setState(() {
      _includeLabour = value;
      if (_includeLabour && _labourItems.isEmpty) {
        _labourItems.add(_LabourInputItem());
      }
    });
  }

  void _addLabourItem() {
    setState(() {
      _labourItems.add(_LabourInputItem());
    });
  }

  void _removeLabourItem(int index) {
    setState(() {
      final removed = _labourItems.removeAt(index);
      removed.dispose();
      if (_labourItems.isEmpty) {
        _includeLabour = false;
      }
    });
    _refreshSmartSuggestions();
  }

  void _toggleIncludeOutsourced(bool value) {
    setState(() {
      _includeOutsourced = value;
      if (_includeOutsourced && _outsourcedItems.isEmpty) {
        _outsourcedItems.add(_OutsourcedInputItem());
      }
    });
  }

  void _addOutsourcedItem() {
    setState(() {
      _outsourcedItems.add(_OutsourcedInputItem());
    });
  }

  void _removeOutsourcedItem(int index) {
    setState(() {
      final removed = _outsourcedItems.removeAt(index);
      removed.dispose();
      if (_outsourcedItems.isEmpty) {
        _includeOutsourced = false;
      }
    });
  }

  void _scheduleSmartSuggestionsRefresh() {
    _suggestionDebounce?.cancel();
    _suggestionDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        _refreshSmartSuggestions();
      }
    });
  }

  Future<void> _refreshSmartSuggestions() async {
    final requestSeq = ++_suggestionRequestSeq;
    try {
      final suggestions =
          await ref.read(billingServiceProvider).getSmartBillSuggestions(
                customer: _selectedCustomer,
                problemDesc: _problemController.text,
                selectedPartIds: _selectedParts.map((e) => e.part.id).toList(),
                existingLabourDescriptions: _includeLabour
                    ? _labourItems.map((e) => e.description).toList()
                    : const [],
              );
      if (!mounted || requestSeq != _suggestionRequestSeq) return;
      setState(() {
        _smartSuggestions = suggestions;
      });
    } catch (_) {}
  }

  void _addSuggestedPart(Part part) {
    if (_selectedParts.any((item) => item.part.id == part.id)) {
      return;
    }
    if (part.currentStock <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${part.partName} is out of stock.')),
      );
      return;
    }
    setState(() {
      _selectedParts.add(_SelectedPart(part: part, quantity: 1));
    });
    _refreshSmartSuggestions();
  }

  void _addSuggestedLabour(LabourSuggestion suggestion) {
    setState(() {
      _includeLabour = true;
      if (_labourItems.length == 1 &&
          _labourItems.first.description.isEmpty &&
          _labourItems.first.amount == 0) {
        _labourItems.first.descriptionController.text = suggestion.description;
        _labourItems.first.chargeController.text =
            suggestion.suggestedCharge.toStringAsFixed(0);
      } else {
        _labourItems.add(
          _LabourInputItem(
            description: suggestion.description,
            charge: suggestion.suggestedCharge.toStringAsFixed(0),
          ),
        );
      }
    });
    _refreshSmartSuggestions();
  }

  Future<void> _createCustomer() async {
    final nameController = TextEditingController();
    final mobileController = TextEditingController();
    final vehicleController = TextEditingController();

    final result = await showDialog<Customer>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('New Customer'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'Customer Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mobileController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Mobile'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: vehicleController,
                  decoration: const InputDecoration(labelText: 'Vehicle'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final mobile = mobileController.text.trim();

                if (name.isEmpty || mobile.isEmpty) {
                  return;
                }

                final customer = await ref
                    .read(customerServiceProvider)
                    .createCustomer(
                      name: name,
                      mobile: mobile,
                      vehicleName: vehicleController.text.trim().isEmpty
                          ? null
                          : vehicleController.text.trim(),
                    );

                if (!context.mounted) {
                  return;
                }

                Navigator.pop(context, customer);

                ref.invalidate(customersProvider);
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    mobileController.dispose();
    vehicleController.dispose();

    if (result != null) {
      setState(() {
        _selectedCustomer = result;
      });
      _refreshSmartSuggestions();
    }
  }

  Future<void> _selectCustomer() async {
    final customers = await ref.read(customerServiceProvider).getCustomers();

    if (!mounted) {
      return;
    }

    final selected = await showDialog<Customer>(
      context: context,
      builder: (context) => _SearchableCustomerDialog(customers: customers),
    );

    if (selected != null) {
      setState(() {
        _selectedCustomer = selected;
      });
      _refreshSmartSuggestions();
    }
  }

  Future<void> _addPart() async {
    final parts = await ref.read(partServiceProvider).getAllParts();

    if (!mounted) {
      return;
    }

    final selected = await showDialog<Part>(
      context: context,
      builder: (context) => _SearchablePartDialog(parts: parts),
    );

    if (selected == null) {
      return;
    }

    if (_selectedParts.any((item) => item.part.id == selected.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This part is already added.')),
      );
      return;
    }

    setState(() {
      _selectedParts.add(_SelectedPart(part: selected, quantity: 1));
    });
    _refreshSmartSuggestions();
  }

  void _removePart(int index) {
    setState(() {
      _selectedParts.removeAt(index);
    });
    _refreshSmartSuggestions();
  }

  void _changeQuantity(int index, int quantity) {
    final item = _selectedParts[index];

    if (quantity < 1) {
      return;
    }

    if (quantity > item.part.currentStock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Only ${item.part.currentStock} units available.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _selectedParts[index] = _SelectedPart(
        part: item.part,
        quantity: quantity,
      );
    });
  }

  Future<void> _generateInvoice() async {
    if (_selectedCustomer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select or create a customer first.')),
      );
      return;
    }

    if (_selectedParts.isEmpty && _labourCharge <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least one part or labour charge.'),
        ),
      );
      return;
    }

    final isEditing = _billingMode == BillingMode.editInvoice;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(isEditing ? 'Update Bill?' : 'Generate Invoice?'),
          content: Text(
            'Customer: ${_selectedCustomer!.name}\n'
            'Parts: ₹${_partsTotal.toStringAsFixed(2)}\n'
            'Labour: ₹${_labourCharge.toStringAsFixed(2)}\n'
            'Total: ₹${_grandTotal.toStringAsFixed(2)}'
            '${_advanceAmount > 0 ? '\nAdvance Deducted: -₹${_advanceAmount.toStringAsFixed(2)}\nBalance to Collect: ₹${_balanceDue.toStringAsFixed(2)}' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(isEditing ? 'Update' : 'Generate'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      final List<LabourEntry> labourEntries = [
        if (_includeLabour)
          ..._labourItems
              .where((item) => item.description.isNotEmpty || item.amount > 0)
              .map(
                (item) => LabourEntry(
                  description: item.description.isEmpty
                      ? 'Labour / Service Charge'
                      : item.description,
                  charge: item.amount,
                ),
              ),
        if (_includeOutsourced)
          ..._outsourcedItems
              .where(
                (item) =>
                    item.description.isNotEmpty ||
                    item.chargeAmount > 0 ||
                    item.costAmount > 0,
              )
              .map(
                (item) => LabourEntry(
                  description: item.description.isEmpty
                      ? 'Workshop Service'
                      : item.description,
                  charge: item.chargeAmount,
                  isOutsourced: true,
                  cost: item.costAmount,
                  vendorName: item.vendorName.isEmpty ? null : item.vendorName,
                ),
              ),
      ];
      final combinedServiceCharge = _labourCharge + _outsourcedChargeTotal;

      if (isEditing) {
        final updatedDetails = await ref.read(billingServiceProvider).editBill(
              invoiceId: widget.existingInvoiceDetails!.invoice.id,
              customerId: _selectedCustomer!.id,
              problemDesc: _problemController.text.trim(),
              labourCharge: combinedServiceCharge,
              labourEntries: labourEntries,
              serviceReport: _serviceReportController.text.trim(),
              partsUsed: _selectedParts
                  .map(
                    (item) => ServicePartInput(
                      partId: item.part.id,
                      quantity: item.quantity,
                    ),
                  )
                  .toList(),
            );

        ref.invalidate(customersProvider);
        ref.invalidate(partsProvider);
        ref.invalidate(invoicesListProvider);
        ref.invalidate(customerServiceRemindersProvider);

        if (!mounted) {
          return;
        }

        Navigator.pop(context, updatedDetails);
        return;
      }

      final invoice = await ref
          .read(billingControllerProvider.notifier)
          .billService(
            customerId: _selectedCustomer!.id,
            problemDesc: _problemController.text.trim(),
            labourCharge: combinedServiceCharge,
            labourEntries: labourEntries,
            serviceReport: _serviceReportController.text.trim(),
            partsUsed: _selectedParts
                .map(
                  (item) => ServicePartInput(
                    partId: item.part.id,
                    quantity: item.quantity,
                  ),
                )
                .toList(),
            existingServiceId: widget.existingPendingJob?.id,
            advanceAmount: _advanceAmount > 0 ? _advanceAmount : null,
          );

      if (!mounted) {
        return;
      }

      final details = await ref
          .read(billingServiceProvider)
          .getInvoiceDetails(invoice.id);

      if (!mounted) {
        return;
      }

      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (context) => InvoiceOverviewScreen(invoiceDetails: details),
        ),
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _selectedCustomer = null;
        _selectedParts.clear();
        _problemController.clear();
        _serviceReportController.clear();
        for (final item in _labourItems) {
          item.dispose();
        }
        _labourItems.clear();
        _includeLabour = false;
        for (final item in _outsourcedItems) {
          item.dispose();
        }
        _outsourcedItems.clear();
        _includeOutsourced = false;
      });

      ref.invalidate(customersProvider);
      ref.invalidate(partsProvider);
      ref.invalidate(invoicesListProvider);
      ref.invalidate(customerServiceRemindersProvider);
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Invoice failed: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final billingState = ref.watch(billingControllerProvider);
    final isLoading = billingState.isLoading;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 900;

    final leftColumnWidgets = [
      _buildCustomerCard(),
      const SizedBox(height: 16),
      _buildJobDetailsCard(),
      const SizedBox(height: 16),
      _buildLabourChargesCard(),
      const SizedBox(height: 16),
      _buildOutsourcedWorkCard(),
    ];

    final rightColumnWidgets = [
      _buildPartsCard(),
      const SizedBox(height: 16),
      _buildTotalCard(),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: _generateInvoice,
        icon: isLoading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(widget.existingInvoiceDetails != null
                ? Icons.save_rounded
                : Icons.receipt_long),
        label: Text(isLoading
            ? (widget.existingInvoiceDetails != null
                ? 'Updating...'
                : 'Generating...')
            : (widget.existingInvoiceDetails != null
                ? 'Update Bill'
                : 'Generate Invoice')),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        leading: widget.existingInvoiceDetails != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.pop(context),
              )
            : appDrawerLeading(context),
        title: Text(widget.existingInvoiceDetails != null
            ? 'Edit Bill #${widget.existingInvoiceDetails!.invoice.invoiceNumber}'
            : 'Billing'),
      ),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: isLoading,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: leftColumnWidgets,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: rightColumnWidgets,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...leftColumnWidgets,
                          const SizedBox(height: 16),
                          ...rightColumnWidgets,
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCustomerCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Customer',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            if (_selectedCustomer == null)
              LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 320;
                  if (isNarrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _selectCustomer,
                          icon: const Icon(Icons.person_search),
                          label: const Text('Select Customer'),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.tonalIcon(
                          onPressed: _createCustomer,
                          icon: const Icon(Icons.person_add),
                          label: const Text('New Customer'),
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _selectCustomer,
                          icon: const Icon(Icons.person_search),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Select Customer'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _createCustomer,
                          icon: const Icon(Icons.person_add),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('New Customer'),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text(_selectedCustomer!.name),
                subtitle: Text(
                  '${_selectedCustomer!.mobile}'
                  '${_selectedCustomer!.vehicleName == null ? '' : ' • ${_selectedCustomer!.vehicleName}'}',
                ),
                trailing: TextButton(
                  onPressed: _selectCustomer,
                  child: const Text('Change'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildJobDetailsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Service Details & Report',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                if (widget.existingPendingJob != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade100,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Active Work Order',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _problemController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Problem / Customer Issues',
                hintText: 'Customer complaints or initial inspection notes',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _scheduleSmartSuggestionsRefresh(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _advanceController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Advance Collected (₹)',
                hintText: '0',
                prefixText: '₹ ',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _serviceReportController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Report (Summary of Service Performed)',
                hintText:
                    'Detailed report of service, repairs, and checks performed (printed on bill)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLabourChargesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.engineering_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Labour Charges',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                Switch(
                  value: _includeLabour,
                  onChanged: _toggleIncludeLabour,
                ),
              ],
            ),
            if (!_includeLabour)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'No labour charges included. Turn on switch to add custom labour services.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              )
            else ...[
              const Divider(height: 20),
              ..._labourItems.asMap().entries.map((entry) {
                final index = entry.key;
                final item = entry.value;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: item.descriptionController,
                          decoration: const InputDecoration(
                            labelText: 'Labour Service Description',
                            hintText: 'e.g. Oil Change, Tuning, Brake Repair',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: item.chargeController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Charge',
                            prefixText: '₹ ',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        onPressed: () => _removeLabourItem(index),
                        icon: const Icon(Icons.delete_outline, color: Colors.red),
                        tooltip: 'Remove',
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _addLabourItem,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Another Labour Service'),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Labour Total: ₹${_labourCharge.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_smartSuggestions.labour.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Suggested Labour',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _smartSuggestions.labour.map((suggestion) {
                  return ActionChip(
                    avatar: const Icon(Icons.auto_awesome, size: 16),
                    label: Text(
                      '+ ${suggestion.description} (₹${suggestion.suggestedCharge.toStringAsFixed(0)})',
                    ),
                    tooltip: suggestion.reason,
                    onPressed: () => _addSuggestedLabour(suggestion),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOutsourcedWorkCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.storefront_outlined,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Outsourced Work',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Cost & vendor stay hidden from customer bill',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _includeOutsourced,
                  onChanged: _toggleIncludeOutsourced,
                ),
              ],
            ),
            if (!_includeOutsourced)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Work done by an outside shop? Turn on to track your cost vs customer price.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              )
            else ...[
              const Divider(height: 20),
              ..._outsourcedItems.asMap().entries.map((entry) {
                final index = entry.key;
                final item = entry.value;
                final margin = item.chargeAmount - item.costAmount;

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withAlpha(80),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: item.descriptionController,
                              decoration: const InputDecoration(
                                labelText: 'Work Description (Shown on Bill)',
                                hintText: 'e.g. Lathe / Painting / Seat Cover',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: item.vendorController,
                              decoration: const InputDecoration(
                                labelText: 'Vendor (Optional)',
                                hintText: 'Owner only',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => _removeOutsourcedItem(index),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.red,
                            ),
                            tooltip: 'Remove',
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: item.costController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Your Cost (Hidden)',
                                prefixText: '₹ ',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: item.chargeController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Customer Price',
                                prefixText: '₹ ',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Chip(
                            label: Text(
                              'Profit: ₹${margin.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: margin >= 0
                                    ? Colors.green.shade800
                                    : Colors.red.shade800,
                              ),
                            ),
                            backgroundColor: margin >= 0
                                ? Colors.green.shade50
                                : Colors.red.shade50,
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _addOutsourcedItem,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Outsourced Work'),
                  ),
                  Text(
                    'Bill: ₹${_outsourcedChargeTotal.toStringAsFixed(0)}  •  Cost: ₹${_outsourcedCostTotal.toStringAsFixed(0)}  •  Profit: ₹${(_outsourcedChargeTotal - _outsourcedCostTotal).toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPartsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Parts',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _addPart,
                  icon: const Icon(Icons.add),
                  label: const Text('Add Part'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_smartSuggestions.parts.isNotEmpty) ...[
              Text(
                'Usually goes with this',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _smartSuggestions.parts.map((suggestion) {
                  return ActionChip(
                    avatar: const Icon(Icons.auto_awesome, size: 16),
                    label: Text(
                      '+ ${suggestion.part.partName} (₹${suggestion.part.sellingPrice.toStringAsFixed(0)})',
                    ),
                    tooltip: suggestion.reason,
                    onPressed: () => _addSuggestedPart(suggestion.part),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],
            if (_selectedParts.isEmpty)
              const Text('No parts added.')
            else
              ..._selectedParts.asMap().entries.map((entry) {
                final index = entry.key;
                final item = entry.value;

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(
                      item.part.partName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '₹${item.part.sellingPrice.toStringAsFixed(2)} × ${item.quantity} = '
                      '₹${(item.part.sellingPrice * item.quantity).toStringAsFixed(2)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    leading: IconButton(
                      onPressed: () => _removePart(index),
                      icon: const Icon(Icons.delete_outline),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: item.quantity <= 1
                              ? null
                              : () {
                                  _changeQuantity(index, item.quantity - 1);
                                },
                          icon: const Icon(Icons.remove),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            '${item.quantity}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () {
                            _changeQuantity(index, item.quantity + 1);
                          },
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildTotalCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _totalRow('Parts', _partsTotal),
            const SizedBox(height: 8),
            _totalRow('Labour', _labourCharge),
            if (_outsourcedChargeTotal > 0) ...[
              const SizedBox(height: 8),
              _totalRow('Outsourced Work', _outsourcedChargeTotal),
            ],
            const Divider(height: 24),
            _totalRow('Total', _grandTotal, bold: true),
            if (_advanceAmount > 0) ...[
              const SizedBox(height: 8),
              _totalRow('Advance Paid', -_advanceAmount, color: Colors.green.shade700),
              const Divider(height: 16),
              _totalRow(
                'Balance to Collect',
                _balanceDue,
                bold: true,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _totalRow(
    String label,
    double amount, {
    bool bold = false,
    Color? color,
  }) {
    final style = TextStyle(
      fontSize: bold ? 20 : 16,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: color,
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: style),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              amount < 0
                  ? '-₹${(-amount).toStringAsFixed(2)}'
                  : '₹${amount.toStringAsFixed(2)}',
              style: style,
            ),
          ),
        ),
      ],
    );
  }
}

class _SelectedPart {
  final Part part;
  final int quantity;

  const _SelectedPart({required this.part, required this.quantity});
}

class _LabourInputItem {
  final TextEditingController descriptionController;
  final TextEditingController chargeController;

  _LabourInputItem({String description = '', String charge = ''})
      : descriptionController = TextEditingController(text: description),
        chargeController = TextEditingController(text: charge);

  void dispose() {
    descriptionController.dispose();
    chargeController.dispose();
  }

  double get amount => double.tryParse(chargeController.text.trim()) ?? 0.0;
  String get description => descriptionController.text.trim();
}

class _OutsourcedInputItem {
  final TextEditingController descriptionController;
  final TextEditingController vendorController;
  final TextEditingController costController;
  final TextEditingController chargeController;

  _OutsourcedInputItem({
    String description = '',
    String vendorName = '',
    String cost = '',
    String charge = '',
  })  : descriptionController = TextEditingController(text: description),
        vendorController = TextEditingController(text: vendorName),
        costController = TextEditingController(text: cost),
        chargeController = TextEditingController(text: charge);

  void dispose() {
    descriptionController.dispose();
    vendorController.dispose();
    costController.dispose();
    chargeController.dispose();
  }

  String get description => descriptionController.text.trim();
  String get vendorName => vendorController.text.trim();
  double get costAmount => double.tryParse(costController.text.trim()) ?? 0.0;
  double get chargeAmount =>
      double.tryParse(chargeController.text.trim()) ?? 0.0;
}

class _SearchablePartDialog extends ConsumerStatefulWidget {
  final List<Part> parts;

  const _SearchablePartDialog({required this.parts});

  @override
  ConsumerState<_SearchablePartDialog> createState() =>
      _SearchablePartDialogState();
}

class _SearchablePartDialogState extends ConsumerState<_SearchablePartDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _selectedCategory;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final partService = ref.read(partServiceProvider);
    final categories = partService.extractCategories(widget.parts);
    final filtered = partService.searchParts(
      widget.parts,
      _query,
      category: _selectedCategory,
    );

    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = (screenSize.width - 48).clamp(260.0, 550.0);
    final dialogHeight = (screenSize.height * 0.75).clamp(280.0, 520.0);

    return AlertDialog(
      title: const Text('Select Part'),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search by part name or part number...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onChanged: (val) {
                setState(() => _query = val.trim());
              },
            ),
            const SizedBox(height: 8),
            if (categories.isNotEmpty) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: _selectedCategory == null,
                      onSelected: (sel) {
                        if (sel) setState(() => _selectedCategory = null);
                      },
                    ),
                    const SizedBox(width: 6),
                    ...categories.map((cat) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(cat),
                          selected: _selectedCategory == cat,
                          onSelected: (sel) {
                            setState(() {
                              _selectedCategory = sel ? cat : null;
                            });
                          },
                        ),
                      );
                    }),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        widget.parts.isEmpty
                            ? 'No parts available.'
                            : 'No parts match "$_query"',
                        style: const TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final part = filtered[index];
                        final inStock = part.currentStock > 0;
                        final isLowStock =
                            inStock && part.currentStock <= part.lowStockThreshold;

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          title: Text(
                            part.partName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${part.partNumber}'
                            '${part.category != null ? ' • ${part.category}' : ''}'
                            '\n₹${part.sellingPrice.toStringAsFixed(2)}',
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: !inStock
                                  ? Colors.red.shade50
                                  : isLowStock
                                      ? Colors.amber.shade50
                                      : Colors.green.shade50,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: !inStock
                                    ? Colors.red.shade300
                                    : isLowStock
                                        ? Colors.amber.shade300
                                        : Colors.green.shade300,
                              ),
                            ),
                            child: Text(
                              !inStock
                                  ? 'Out of Stock'
                                  : 'Stock: ${part.currentStock}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: !inStock
                                    ? Colors.red.shade900
                                    : isLowStock
                                        ? Colors.amber.shade900
                                        : Colors.green.shade900,
                              ),
                            ),
                          ),
                          enabled: inStock,
                          onTap: inStock
                              ? () => Navigator.pop(context, part)
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _SearchableCustomerDialog extends StatefulWidget {
  final List<Customer> customers;

  const _SearchableCustomerDialog({required this.customers});

  @override
  State<_SearchableCustomerDialog> createState() =>
      _SearchableCustomerDialogState();
}

class _SearchableCustomerDialogState extends State<_SearchableCustomerDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.customers.where((c) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      final nameMatches = c.name.toLowerCase().contains(q);
      final phoneMatches = c.mobile.contains(q);
      final vehicleMatches = c.vehicleName?.toLowerCase().contains(q) ?? false;
      return nameMatches || phoneMatches || vehicleMatches;
    }).toList();

    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = (screenSize.width - 48).clamp(260.0, 500.0);
    final dialogHeight = (screenSize.height * 0.75).clamp(280.0, 480.0);

    return AlertDialog(
      title: const Text('Select Customer'),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search by name, mobile, or vehicle...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onChanged: (val) {
                setState(() => _query = val.trim());
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        widget.customers.isEmpty
                            ? 'No customers found.'
                            : 'No customer matches "$_query"',
                        style: const TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final customer = filtered[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          title: Text(
                            customer.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${customer.mobile}'
                            '${customer.vehicleName == null ? '' : ' • ${customer.vehicleName}'}',
                          ),
                          onTap: () => Navigator.pop(context, customer),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
