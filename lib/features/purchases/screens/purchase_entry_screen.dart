import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../parts/parts.dart';
import '../providers/purchase_provider.dart';
import 'bulk_purchase_scan_screen.dart';

class PurchaseEntryScreen extends ConsumerStatefulWidget {
  final Part? preselectedPart;
  final String? preselectedPartId;

  const PurchaseEntryScreen({
    super.key,
    this.preselectedPart,
    this.preselectedPartId,
  });

  @override
  ConsumerState<PurchaseEntryScreen> createState() =>
      _PurchaseEntryScreenState();
}

class _PurchaseEntryScreenState
    extends ConsumerState<PurchaseEntryScreen> {
  final _formKey = GlobalKey<FormState>();

  final _quantityController = TextEditingController();
  final _purchasePriceController = TextEditingController();

  Part? _selectedPart;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.preselectedPart != null) {
      _selectedPart = widget.preselectedPart;
      _purchasePriceController.text =
          widget.preselectedPart!.purchasePrice.toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _purchasePriceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final part = _selectedPart;

    if (part == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a part.'),
        ),
      );
      return;
    }

    setState(() {
      _saving = true;
    });

    try {
      final quantity = int.parse(
        _quantityController.text.trim(),
      );

      final purchasePrice = double.parse(
        _purchasePriceController.text.trim(),
      );

      await ref.read(purchasesProvider.notifier).recordPurchase(
            partId: part.id,
            quantity: quantity,
            price: purchasePrice,
          );

      final purchaseState = ref.read(purchasesProvider);

      if (purchaseState.hasError) {
        throw purchaseState.error!;
      }

      ref.invalidate(partsProvider);

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Purchase recorded successfully.'),
        ),
      );

      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString()),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final partsAsync = ref.watch(partsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.preselectedPart != null
            ? 'Add Stock: ${widget.preselectedPart!.partName}'
            : 'Add Stock / Purchase'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.document_scanner_outlined),
                      title: const Text('Scan Supplier Bill (Bulk)'),
                      subtitle: const Text(
                        'Photo-to-purchase with AI synonym matching',
                      ),
                      trailing: const Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('PRO', style: TextStyle(fontSize: 11)),
                      ),
                      onTap: () async {
                        final saved = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const BulkPurchaseScanScreen(),
                          ),
                        );
                        if (saved == true && context.mounted) {
                          Navigator.of(context).pop(true);
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  partsAsync.when(
                    loading: () => const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                    error: (error, _) => Text(
                      error.toString(),
                    ),
                    data: (parts) {
                      if (parts.isEmpty) {
                        return const Text(
                          'No parts available. Add a part first.',
                        );
                      }

                      final activePartId =
                          _selectedPart?.id ?? widget.preselectedPartId;
                      final effectivePart = parts
                          .where((p) => p.id == activePartId)
                          .firstOrNull;
                      if (_selectedPart == null && effectivePart != null) {
                        _selectedPart = effectivePart;
                        if (_purchasePriceController.text.isEmpty) {
                          _purchasePriceController.text =
                              effectivePart.purchasePrice.toStringAsFixed(2);
                        }
                      }

                      return DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: effectivePart?.id,
                        decoration: const InputDecoration(
                          labelText: 'Part',
                          border: OutlineInputBorder(),
                        ),
                        items: parts.map((part) {
                          return DropdownMenuItem<String>(
                            value: part.id,
                            child: Text(
                              '${part.partNumber} - ${part.partName}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: _saving
                            ? null
                            : (partId) {
                                final matched = parts
                                    .where((p) => p.id == partId)
                                    .firstOrNull;
                                setState(() {
                                  _selectedPart = matched;
                                  if (matched != null) {
                                    _purchasePriceController.text =
                                        matched.purchasePrice.toStringAsFixed(2);
                                  }
                                });
                              },
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Select a part';
                          }
                          return null;
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _quantityController,
                    decoration: const InputDecoration(
                      labelText: 'Quantity',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    validator: _validateQuantity,
                  ),
                  const SizedBox(height: 16),
                  if (_selectedPart != null) ...[
                    Card(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: Theme.of(context).colorScheme.primary,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Catalog Worth: ₹${_selectedPart!.purchasePrice.toStringAsFixed(2)} per unit',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  TextFormField(
                    controller: _purchasePriceController,
                    decoration: const InputDecoration(
                      labelText: 'Amount Paid (per unit)',
                      helperText:
                          'Enter the actual price you paid, not the catalog worth',
                      prefixText: '₹ ',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    validator: _validatePrice,
                    onFieldSubmitted: (_) {
                      if (!_saving) {
                        _save();
                      }
                    },
                  ),
                  const SizedBox(height: 24),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 50),
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(),
                            )
                          : const Text('Record Purchase'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _validateQuantity(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Enter quantity';
    }

    final quantity = int.tryParse(value.trim());

    if (quantity == null) {
      return 'Enter a valid whole number';
    }

    if (quantity <= 0) {
      return 'Quantity must be greater than zero';
    }

    return null;
  }

  String? _validatePrice(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Enter purchase price';
    }

    final price = double.tryParse(value.trim());

    if (price == null) {
      return 'Enter a valid price';
    }

    if (price < 0) {
      return 'Price cannot be negative';
    }

    return null;
  }
}