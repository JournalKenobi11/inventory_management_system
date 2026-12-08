import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/feature_gate/feature_gated_widget.dart';
import '../../parts/parts.dart';
import '../models/bulk_purchase_models.dart';
import '../providers/purchase_provider.dart';

class BulkPurchaseScanScreen extends ConsumerStatefulWidget {
  final BulkPurchaseScanDraft? initialDraft;

  const BulkPurchaseScanScreen({
    super.key,
    this.initialDraft,
  });

  @override
  ConsumerState<BulkPurchaseScanScreen> createState() =>
      _BulkPurchaseScanScreenState();
}

class _BulkPurchaseScanScreenState
    extends ConsumerState<BulkPurchaseScanScreen> {
  bool _loadingGate = true;
  bool _isProUnlocked = false;
  bool _scanning = false;
  bool _saving = false;
  String? _selectedFileName;
  String? _errorMessage;
  BulkPurchaseScanDraft? _draft;
  List<_EditableLineState> _lines = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialDraft != null) {
      _applyDraft(widget.initialDraft!);
    }
    _checkEntitlement();
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _checkEntitlement() async {
    final unlocked =
        await ref.read(purchaseServiceProvider).isInvoiceScanUnlocked();
    if (!mounted) return;
    setState(() {
      _isProUnlocked = unlocked;
      _loadingGate = false;
    });
  }

  void _applyDraft(BulkPurchaseScanDraft draft) {
    for (final old in _lines) {
      old.dispose();
    }
    _draft = draft;
    _lines = draft.lines.map(_EditableLineState.fromDraft).toList();
  }

  Future<void> _pickAndScanInvoice() async {
    setState(() {
      _errorMessage = null;
    });

    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Select supplier invoice photo',
      type: FileType.image,
    );
    if (picked.isEmpty) {
      return;
    }

    final file = picked.first;
    final filePath = file.path;
    if (filePath == null || filePath.isEmpty) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not read the selected image file.';
      });
      return;
    }

    final bytes = await File(filePath).readAsBytes();
    if (bytes.isEmpty) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Selected image file is empty.';
      });
      return;
    }

    final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
    final mimeType = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };

    setState(() {
      _scanning = true;
      _selectedFileName = file.name;
      _errorMessage = null;
    });

    try {
      final draft = await ref.read(purchaseServiceProvider).scanSupplierInvoice(
            imageBytes: bytes,
            mimeType: mimeType,
          );
      if (!mounted) return;
      setState(() {
        _applyDraft(draft);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _scanning = false;
        });
      }
    }
  }

  Future<void> _pickReplacementPart(_EditableLineState line) async {
    final parts = await ref.read(partServiceProvider).getAllParts();
    if (!mounted) return;

    final chosen = await showDialog<Part>(
      context: context,
      builder: (_) => _BulkPartPickerDialog(
        parts: parts,
        initialQuery: line.draft.extracted.rawName,
      ),
    );

    if (chosen != null) {
      setState(() {
        line.matchedPart = chosen;
        line.createNewPart = false;
      });
    }
  }

  Future<void> _saveBulkPurchases() async {
    final selectedLines = _lines.where((l) => l.included).toList();
    if (selectedLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one item to save.')),
      );
      return;
    }

    final inputs = <BulkPurchaseLineInput>[];
    for (var i = 0; i < selectedLines.length; i++) {
      final line = selectedLines[i];
      final qty = int.tryParse(line.qtyController.text.trim()) ?? 0;
      final unitCost = double.tryParse(line.costController.text.trim());
      if (qty <= 0 || unitCost == null || unitCost < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Check quantity and unit cost for "${line.draft.extracted.rawName}".',
            ),
          ),
        );
        return;
      }

      if (line.createNewPart || line.matchedPart == null) {
        final partNumber = line.partNumberController.text.trim();
        final partName = line.partNameController.text.trim();
        final sellingPrice =
            double.tryParse(line.sellingPriceController.text.trim());
        if (partNumber.isEmpty ||
            partName.isEmpty ||
            sellingPrice == null ||
            sellingPrice < 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Enter valid Part Number, Name, and Selling Price for "$partName".',
              ),
            ),
          );
          return;
        }
        inputs.add(
          BulkPurchaseLineInput.createNew(
            newPart: NewPartBulkSpec(
              partNumber: partNumber,
              partName: partName,
              category: line.categoryController.text.trim().isEmpty
                  ? null
                  : line.categoryController.text.trim(),
              sellingPrice: sellingPrice,
            ),
            quantity: qty,
            unitCost: unitCost,
          ),
        );
      } else {
        inputs.add(
          BulkPurchaseLineInput.existing(
            partId: line.matchedPart!.id,
            quantity: qty,
            unitCost: unitCost,
            updateCatalogPurchasePrice: line.updateCatalogPrice,
          ),
        );
      }
    }

    setState(() {
      _saving = true;
    });

    try {
      final result =
          await ref.read(purchasesProvider.notifier).recordBulkPurchases(
                inputs,
                supplierName: _draft?.supplierName,
              );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${result.purchases.length} purchases (${result.totalUnits} units).',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  double get _selectedTotal {
    var total = 0.0;
    for (final line in _lines) {
      if (!line.included) continue;
      final qty = int.tryParse(line.qtyController.text.trim()) ?? 0;
      final cost = double.tryParse(line.costController.text.trim()) ?? 0.0;
      total += qty * cost;
    }
    return total;
  }

  int get _selectedCount => _lines.where((l) => l.included).length;

  @override
  Widget build(BuildContext context) {
    final existingParts = ref.watch(partsProvider).maybeWhen(
          data: (parts) => parts,
          orElse: () => const <Part>[],
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Supplier Bill (Bulk)'),
      ),
      body: SafeArea(
        child: _loadingGate
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            FeatureGatedWidget(
                              isUnlocked: _isProUnlocked,
                              lockedMessage:
                                  'Photo-to-Purchase Bill scanning with AI synonym matching is a Pro feature.',
                              child: _buildUploadCard(context),
                            ),
                            if (_errorMessage != null) ...[
                              const SizedBox(height: 12),
                              Card(
                                color: Theme.of(context)
                                    .colorScheme
                                    .errorContainer,
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    _errorMessage!,
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onErrorContainer,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (_draft != null) ...[
                              const SizedBox(height: 16),
                              _buildDraftHeader(context, _draft!),
                              const SizedBox(height: 12),
                              if (_lines.isEmpty)
                                const Card(
                                  child: Padding(
                                    padding: EdgeInsets.all(16),
                                    child: Text(
                                      'No line items were extracted from this bill.',
                                    ),
                                  ),
                                )
                              else
                                ..._lines.asMap().entries.map((entry) {
                                  return _buildLineCard(
                                    context,
                                    entry.key,
                                    entry.value,
                                    existingParts,
                                  );
                                }),
                            ],
                          ],
                        ),
                      ),
                      if (_draft != null && _lines.isNotEmpty)
                        _buildBottomBar(context),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildUploadCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.document_scanner_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Supplier Invoice Photo → Bulk Stock Entry',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Select a supplier bill photo to extract all parts, quantities, and landed unit costs, then match synonyms against your catalog.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_selectedFileName != null) ...[
              const SizedBox(height: 8),
              Text(
                'Selected: $_selectedFileName',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _scanning || _saving ? null : _pickAndScanInvoice,
              icon: _scanning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.photo_library_outlined),
              label: Text(
                _scanning
                    ? 'Extracting & Matching...'
                    : _draft == null
                        ? 'Select Bill Photo'
                        : 'Scan Another Bill',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftHeader(
    BuildContext context,
    BulkPurchaseScanDraft draft,
  ) {
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                if (draft.supplierName != null &&
                    draft.supplierName!.isNotEmpty)
                  Text(
                    'Supplier: ${draft.supplierName}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                if (draft.invoiceDate != null && draft.invoiceDate!.isNotEmpty)
                  Text('Date: ${draft.invoiceDate}'),
                if (draft.invoiceTotal != null)
                  Text(
                    'Bill Total: ₹${draft.invoiceTotal!.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
              ],
            ),
            if (draft.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...draft.warnings.map(
                (w) => Text(
                  '⚠ $w',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.amber.shade900,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLineCard(
    BuildContext context,
    int index,
    _EditableLineState line,
    List<Part> existingParts,
  ) {
    final draft = line.draft;
    final matchLabel = line.createNewPart || line.matchedPart == null
        ? 'New Part'
        : line.matchedPart!.id != draft.matchedPart?.id
            ? 'Matched (Manual)'
            : switch (draft.matchReason) {
                'exact_part_number' => 'Matched (Exact Code)',
                'semantic_synonym' => 'Matched (Synonym AI)',
                _ => 'Matched (Fuzzy)',
              };
    final currentCost =
        double.tryParse(line.costController.text.trim()) ??
        draft.extracted.unitCost;
    final dynamicDeltaPercent = (line.matchedPart != null &&
            line.matchedPart!.purchasePrice > 0)
        ? ((currentCost - line.matchedPart!.purchasePrice) /
                line.matchedPart!.purchasePrice) *
            100.0
        : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  value: line.included,
                  onChanged: (val) {
                    setState(() => line.included = val ?? true);
                  },
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${index + 1}. ${draft.extracted.rawName}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              matchLabel,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                          if (draft.hasMathMismatch)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: Colors.amber.shade100,
                              label: const Text(
                                'Check Qty × Cost',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          if (draft.extracted.confidence < 0.8)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: Colors.amber.shade100,
                              label: const Text(
                                'Low OCR confidence',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (line.included) ...[
              const Divider(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _pickReplacementPart(line),
                    icon: const Icon(Icons.search, size: 16),
                    label: Text(
                      line.matchedPart == null
                          ? 'Match Existing Part'
                          : 'Change Match',
                    ),
                  ),
                  if (line.matchedPart != null)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          line.createNewPart = !line.createNewPart;
                        });
                      },
                      child: Text(
                        line.createNewPart
                            ? 'Use Matched Part Instead'
                            : 'Create as New Part',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (!line.createNewPart && line.matchedPart != null) ...[
                Text(
                  'Catalog: ${line.matchedPart!.partName} (${line.matchedPart!.partNumber}) • Stock: ${line.matchedPart!.currentStock}',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (dynamicDeltaPercent != null &&
                    dynamicDeltaPercent.abs() >= 1.0)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: line.updateCatalogPrice,
                    onChanged: (v) {
                      setState(() => line.updateCatalogPrice = v ?? false);
                    },
                    title: Text(
                      'Update catalog cost ₹${line.matchedPart!.purchasePrice.toStringAsFixed(0)} → ₹${line.costController.text} (${dynamicDeltaPercent >= 0 ? '+' : ''}${dynamicDeltaPercent.toStringAsFixed(1)}%)',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ] else ...[
                TextField(
                  controller: line.partNumberController,
                  decoration: const InputDecoration(
                    labelText: 'New Part Number',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: line.partNameController,
                  decoration: const InputDecoration(
                    labelText: 'New Part Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: line.categoryController,
                        decoration: InputDecoration(
                          labelText: 'Category',
                          hintText: ref
                                  .read(partServiceProvider)
                                  .predictCategory(
                                    partName: line.partNameController.text,
                                    existingParts: existingParts,
                                  )
                                  ?.category ??
                              'e.g. brakes',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: line.sellingPriceController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Selling Price',
                          prefixText: '₹ ',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: line.qtyController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Qty',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: line.costController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Unit Cost',
                        prefixText: '₹ ',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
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

  Widget _buildBottomBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$_selectedCount selected • ₹${_selectedTotal.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (_draft?.invoiceTotal != null)
                  Text(
                    'Bill Total: ₹${_draft!.invoiceTotal!.toStringAsFixed(2)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          FilledButton(
            onPressed: _saving ? null : _saveBulkPurchases,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text('Save $_selectedCount Purchases'),
          ),
        ],
      ),
    );
  }
}

class _EditableLineState {
  final BulkPurchaseDraftLine draft;
  bool included = true;
  Part? matchedPart;
  bool createNewPart;
  bool updateCatalogPrice = false;
  final TextEditingController qtyController;
  final TextEditingController costController;
  final TextEditingController partNumberController;
  final TextEditingController partNameController;
  final TextEditingController categoryController;
  final TextEditingController sellingPriceController;

  _EditableLineState({
    required this.draft,
    required this.matchedPart,
    required this.createNewPart,
    required this.qtyController,
    required this.costController,
    required this.partNumberController,
    required this.partNameController,
    required this.categoryController,
    required this.sellingPriceController,
  });

  factory _EditableLineState.fromDraft(BulkPurchaseDraftLine draft) {
    return _EditableLineState(
      draft: draft,
      matchedPart: draft.matchedPart,
      createNewPart: draft.matchedPart == null,
      qtyController: TextEditingController(
        text: draft.extracted.quantity.toString(),
      ),
      costController: TextEditingController(
        text: draft.extracted.unitCost.toStringAsFixed(2),
      ),
      partNumberController: TextEditingController(
        text: draft.suggestedPartNumber,
      ),
      partNameController: TextEditingController(
        text: draft.suggestedPartName,
      ),
      categoryController: TextEditingController(
        text: draft.suggestedCategory ?? '',
      ),
      sellingPriceController: TextEditingController(
        text: draft.suggestedSellingPrice.toStringAsFixed(2),
      ),
    );
  }

  void dispose() {
    qtyController.dispose();
    costController.dispose();
    partNumberController.dispose();
    partNameController.dispose();
    categoryController.dispose();
    sellingPriceController.dispose();
  }
}

class _BulkPartPickerDialog extends ConsumerStatefulWidget {
  final List<Part> parts;
  final String initialQuery;

  const _BulkPartPickerDialog({
    required this.parts,
    required this.initialQuery,
  });

  @override
  ConsumerState<_BulkPartPickerDialog> createState() =>
      _BulkPartPickerDialogState();
}

class _BulkPartPickerDialogState extends ConsumerState<_BulkPartPickerDialog> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = ref
        .read(partServiceProvider)
        .searchParts(widget.parts, _searchController.text);

    return AlertDialog(
      title: const Text('Match Catalog Part'),
      content: SizedBox(
        width: 420,
        height: 400,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search part name or number...',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
                      ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.isEmpty
                  ? const Center(child: Text('No matching catalog parts.'))
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final part = results[index];
                        return ListTile(
                          title: Text(part.partName),
                          subtitle: Text(
                            '${part.partNumber} • Cost ₹${part.purchasePrice.toStringAsFixed(0)} • Stock ${part.currentStock}',
                          ),
                          onTap: () => Navigator.pop(context, part),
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
