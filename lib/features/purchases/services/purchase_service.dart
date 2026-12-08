import 'dart:typed_data';

import '../../../core/database/transaction_runner.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/feature_gate/feature_key.dart';
import '../../../core/utils/id_generator.dart';
import '../../parts/parts.dart';
import '../models/bulk_purchase_models.dart';
import '../models/purchase.dart';
import '../repositories/interfaces/purchase_invoice_scan_repository.dart';
import '../repositories/interfaces/purchase_repository.dart';

class PurchaseService {
  final PurchaseRepository purchaseRepository;
  final PartService partService;
  final TransactionRunner transactionRunner;
  final OutboxMutationRecorder? recordMutation;
  final FeatureGateService? featureGate;
  final PurchaseInvoiceScanRepository? invoiceScanRepository;

  PurchaseService(
    this.purchaseRepository,
    this.partService,
    this.transactionRunner, [
    this.recordMutation,
    this.featureGate,
    this.invoiceScanRepository,
  ]);

  Future<Purchase> recordPurchase({
    required String partId,
    required int quantity,
    required double price,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    if (partId.trim().isEmpty) {
      throw ValidationException('Part ID cannot be empty.');
    }

    if (quantity <= 0) {
      throw ValidationException(
        'Purchase quantity must be greater than zero.',
      );
    }

    if (price < 0) {
      throw ValidationException(
        'Purchase price cannot be negative.',
      );
    }

    final part = await partService.getPartById(partId);

    if (part == null) {
      throw NotFoundException('Part', partId);
    }

    final purchase = Purchase(
      id: IdGenerator.generate(),
      partId: partId,
      quantity: quantity,
      purchasePrice: price,
      purchaseDate: DateTime.now().toIso8601String(),
    );

    return transactionRunner.run(() async {
      final createdPurchase =
          await purchaseRepository.create(purchase);

      await partService.adjustStock(
        partId,
        quantity,
        movementType: 'purchase',
        referenceId: createdPurchase.id,
        notes: 'Stock purchase @ ₹${price.toStringAsFixed(2)}',
      );

      if (recordMutation != null) {
        await recordMutation!(
          entityType: 'purchase',
          entityId: createdPurchase.id,
          operation: 'upsert',
          payload: createdPurchase.toJson(),
        );
      }

      return createdPurchase;
    });
  }

  Future<List<Purchase>> getPurchasesByPartId(
    String partId,
  ) {
    return purchaseRepository.getByPartId(partId);
  }

  Future<List<Purchase>> getAllPurchases() {
    return purchaseRepository.getAll();
  }

  /// Returns true when the shop has an active Pro entitlement for invoice scanning.
  Future<bool> isInvoiceScanUnlocked() async {
    if (featureGate == null) return true;
    final eval = await featureGate!.evaluate();
    if (eval.isReadOnly || !eval.isSubscriptionActive || eval.payload == null) {
      return false;
    }
    return eval.tier == SubscriptionTier.pro ||
        eval.payload!.features.contains(FeatureKey.invoiceScan);
  }

  /// Uploads an invoice image to the backend Vision + pgvector matcher and hydrates
  /// editable draft rows against the local catalog.
  Future<BulkPurchaseScanDraft> scanSupplierInvoice({
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
      final unlocked = await isInvoiceScanUnlocked();
      if (!unlocked) {
        throw FeatureGatedException(
          'Photo-to-Purchase Bill scanning requires an active Pro subscription.',
        );
      }
    }

    if (imageBytes.isEmpty) {
      throw ValidationException('Select a valid invoice image.');
    }

    if (invoiceScanRepository == null) {
      throw ValidationException('Invoice scanning service is not configured.');
    }

    final extracted = await invoiceScanRepository!.extractFromInvoiceImage(
      imageBytes: imageBytes,
      mimeType: mimeType,
    );

    return buildDraftFromExtractedResult(extracted);
  }

  /// Hydrates raw extracted invoice items against existing shop parts and category priors.
  Future<BulkPurchaseScanDraft> buildDraftFromExtractedResult(
    ExtractedInvoiceResult extracted,
  ) async {
    final existingParts = await partService.getAllParts();
    final partById = <String, Part>{for (final p in existingParts) p.id: p};
    final usedPartNumbers = existingParts
        .map((p) => p.partNumber.trim().toLowerCase())
        .toSet();

    final draftLines = <BulkPurchaseDraftLine>[];
    for (final item in extracted.items) {
      Part? matchedPart;
      var matchScore = 0.0;
      var matchReason = 'new_part';

      if (item.matchedPartId != null &&
          partById.containsKey(item.matchedPartId)) {
        matchedPart = partById[item.matchedPartId];
        matchScore = item.matchScore ?? 0.9;
        matchReason = item.matchReason?.isNotEmpty == true
            ? item.matchReason!
            : 'semantic_synonym';
      } else {
        final localMatch = partService.findBestCatalogMatch(
          rawName: item.suggestedCleanName?.isNotEmpty == true
              ? item.suggestedCleanName!
              : item.rawName,
          partNumber: item.partNumber,
          existingParts: existingParts,
        );
        if (localMatch != null) {
          matchedPart = localMatch.part;
          matchScore = localMatch.score;
          matchReason = localMatch.reason;
        }
      }

      final alternateParts = <Part>[];
      for (final alt in item.alternateMatches) {
        final p = partById[alt.partId];
        if (p != null && p.id != matchedPart?.id) {
          alternateParts.add(p);
        }
      }

      final cleanName = (item.suggestedCleanName?.isNotEmpty == true
              ? item.suggestedCleanName!
              : item.rawName)
          .trim()
          .toLowerCase();

      final suggestedNumber = _resolveCandidatePartNumber(
        rawNumber: item.partNumber,
        fallbackName: cleanName,
        usedPartNumbers: usedPartNumbers,
      );
      if (matchedPart == null) {
        usedPartNumbers.add(suggestedNumber);
      }

      final predictedCategory = item.suggestedCategory?.isNotEmpty == true
          ? item.suggestedCategory!.trim().toLowerCase()
          : partService
              .predictCategory(
                partName: cleanName,
                partNumber: suggestedNumber,
                existingParts: existingParts,
              )
              ?.category;

      final suggestedSellingPrice = item.mrp != null && item.mrp! > 0
          ? item.mrp!
          : ((item.unitCost * 1.25).ceilToDouble());

      final hasMathMismatch = item.lineTotal != null &&
          item.lineTotal! > 0 &&
          ((item.quantity * item.unitCost) - item.lineTotal!).abs() > 1.0;

      double? priceDeltaPercent;
      if (matchedPart != null && matchedPart.purchasePrice > 0) {
        priceDeltaPercent = ((item.unitCost - matchedPart.purchasePrice) /
                matchedPart.purchasePrice) *
            100.0;
      }

      draftLines.add(
        BulkPurchaseDraftLine(
          extracted: item,
          matchedPart: matchedPart,
          matchScore: matchScore,
          matchReason: matchReason,
          alternateParts: alternateParts,
          suggestedPartNumber: suggestedNumber,
          suggestedPartName: cleanName,
          suggestedCategory: predictedCategory,
          suggestedSellingPrice: suggestedSellingPrice,
          hasMathMismatch: hasMathMismatch,
          priceDeltaPercent: priceDeltaPercent,
        ),
      );
    }

    return BulkPurchaseScanDraft(
      supplierName: extracted.supplierName,
      invoiceDate: extracted.invoiceDate,
      invoiceTotal: extracted.invoiceTotal,
      warnings: extracted.warnings,
      lines: draftLines,
    );
  }

  /// Atomically creates new parts (if needed), records purchases, adjusts stock,
  /// and queues sync mutations inside a single DB transaction.
  Future<BulkPurchaseResult> recordBulkPurchases(
    List<BulkPurchaseLineInput> lines, {
    String? supplierName,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    if (lines.isEmpty) {
      throw ValidationException('Add at least one purchase item to save.');
    }

    final seenNewNumbers = <String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.quantity <= 0) {
        throw ValidationException(
          'Line ${i + 1}: Purchase quantity must be greater than zero.',
        );
      }
      if (line.unitCost < 0) {
        throw ValidationException(
          'Line ${i + 1}: Unit cost cannot be negative.',
        );
      }

      if (line.existingPartId != null) {
        if (line.existingPartId!.trim().isEmpty) {
          throw ValidationException('Line ${i + 1}: Select a valid part.');
        }
        if (line.updatedSellingPrice != null && line.updatedSellingPrice! < 0) {
          throw ValidationException(
            'Line ${i + 1}: Selling price cannot be negative.',
          );
        }
      } else if (line.newPart != null) {
        final np = line.newPart!;
        final normNumber = np.partNumber.trim().toLowerCase();
        if (normNumber.isEmpty) {
          throw ValidationException(
            'Line ${i + 1}: Part number cannot be empty.',
          );
        }
        if (np.partName.trim().isEmpty) {
          throw ValidationException(
            'Line ${i + 1}: Part name cannot be empty.',
          );
        }
        if (np.sellingPrice < 0) {
          throw ValidationException(
            'Line ${i + 1}: Selling price cannot be negative.',
          );
        }
        if (!seenNewNumbers.add(normNumber)) {
          throw ValidationException(
            'Duplicate new part number "$normNumber" in bulk bill.',
          );
        }
      } else {
        throw ValidationException(
          'Line ${i + 1}: Must reference an existing or new part.',
        );
      }
    }

    final notePrefix =
        supplierName != null && supplierName.trim().isNotEmpty
            ? 'Bulk bill (${supplierName.trim()})'
            : 'Bulk bill purchase';

    return transactionRunner.run(() async {
      final createdPurchases = <Purchase>[];
      final createdParts = <Part>[];
      final updatedParts = <Part>[];
      final nowIso = DateTime.now().toIso8601String();

      for (final line in lines) {
        late final String targetPartId;

        if (line.newPart != null) {
          final spec = line.newPart!;
          final createdPart = await partService.createPart(
            partNumber: spec.partNumber,
            partName: spec.partName,
            category: spec.category,
            purchasePrice: line.unitCost,
            sellingPrice: spec.sellingPrice,
            currentStock: 0,
            lowStockThreshold: spec.lowStockThreshold,
          );
          targetPartId = createdPart.id;
          createdParts.add(createdPart);

          if (recordMutation != null) {
            await recordMutation!(
              entityType: 'part',
              entityId: createdPart.id,
              operation: 'upsert',
              payload: createdPart.toJson(),
            );
          }
        } else {
          final existing = await partService.getPartById(line.existingPartId!);
          if (existing == null) {
            throw NotFoundException('Part', line.existingPartId!);
          }
          targetPartId = existing.id;

          if (line.updateCatalogPurchasePrice ||
              line.updatedSellingPrice != null) {
            final updatedPart = existing.copyWith(
              purchasePrice: line.updateCatalogPurchasePrice
                  ? line.unitCost
                  : existing.purchasePrice,
              sellingPrice: line.updatedSellingPrice ?? existing.sellingPrice,
            );
            await partService.updatePart(updatedPart);
            updatedParts.add(updatedPart);

            if (recordMutation != null) {
              await recordMutation!(
                entityType: 'part',
                entityId: updatedPart.id,
                operation: 'upsert',
                payload: updatedPart.toJson(),
              );
            }
          }
        }

        final purchase = Purchase(
          id: IdGenerator.generate(),
          partId: targetPartId,
          quantity: line.quantity,
          purchasePrice: line.unitCost,
          purchaseDate: nowIso,
        );

        final createdPurchase = await purchaseRepository.create(purchase);
        await partService.adjustStock(
          targetPartId,
          line.quantity,
          movementType: 'purchase',
          referenceId: createdPurchase.id,
          notes: '$notePrefix @ ₹${line.unitCost.toStringAsFixed(2)}',
        );

        if (recordMutation != null) {
          await recordMutation!(
            entityType: 'purchase',
            entityId: createdPurchase.id,
            operation: 'upsert',
            payload: createdPurchase.toJson(),
          );
        }

        createdPurchases.add(createdPurchase);
      }

      return BulkPurchaseResult(
        purchases: createdPurchases,
        createdParts: createdParts,
        updatedParts: updatedParts,
      );
    });
  }

  String _resolveCandidatePartNumber({
    String? rawNumber,
    required String fallbackName,
    required Set<String> usedPartNumbers,
  }) {
    final cleanedRaw = rawNumber?.trim().toLowerCase() ?? '';
    if (cleanedRaw.isNotEmpty && !usedPartNumbers.contains(cleanedRaw)) {
      return cleanedRaw;
    }

    final baseSlug = fallbackName
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final prefix = baseSlug.isEmpty
        ? 'part'
        : (baseSlug.length > 16 ? baseSlug.substring(0, 16) : baseSlug);

    var candidate = prefix;
    var suffix = 2;
    while (usedPartNumbers.contains(candidate)) {
      candidate = '$prefix-$suffix';
      suffix++;
    }
    return candidate;
  }
}