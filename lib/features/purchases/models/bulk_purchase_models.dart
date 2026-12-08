import '../../parts/parts.dart';
import 'purchase.dart';

class ExtractedAlternateMatch {
  final String partId;
  final String partName;
  final double score;

  const ExtractedAlternateMatch({
    required this.partId,
    required this.partName,
    required this.score,
  });

  factory ExtractedAlternateMatch.fromJson(Map<String, dynamic> json) {
    return ExtractedAlternateMatch(
      partId: json['part_id'] as String? ?? '',
      partName: json['part_name'] as String? ?? '',
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class ExtractedInvoiceItem {
  final String rawName;
  final String? partNumber;
  final int quantity;
  final double unitCost;
  final double? mrp;
  final double? lineTotal;
  final double confidence;
  final String? matchedPartId;
  final double? matchScore;
  final String? matchReason;
  final List<ExtractedAlternateMatch> alternateMatches;
  final String? suggestedCategory;
  final String? suggestedCleanName;

  const ExtractedInvoiceItem({
    required this.rawName,
    this.partNumber,
    required this.quantity,
    required this.unitCost,
    this.mrp,
    this.lineTotal,
    this.confidence = 1.0,
    this.matchedPartId,
    this.matchScore,
    this.matchReason,
    this.alternateMatches = const [],
    this.suggestedCategory,
    this.suggestedCleanName,
  });

  factory ExtractedInvoiceItem.fromJson(Map<String, dynamic> json) {
    final alternates = (json['alternate_matches'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ExtractedAlternateMatch.fromJson)
        .where((e) => e.partId.isNotEmpty)
        .toList(growable: false);

    return ExtractedInvoiceItem(
      rawName: (json['raw_name'] as String? ?? '').trim(),
      partNumber: (json['part_number'] as String?)?.trim(),
      quantity: ((json['quantity'] as num?)?.round() ?? 1).clamp(1, 1000000),
      unitCost: (json['unit_cost'] as num?)?.toDouble() ?? 0.0,
      mrp: (json['mrp'] as num?)?.toDouble(),
      lineTotal: (json['line_total'] as num?)?.toDouble(),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 1.0,
      matchedPartId: (json['matched_part_id'] as String?)?.trim(),
      matchScore: (json['match_score'] as num?)?.toDouble(),
      matchReason: (json['match_reason'] as String?)?.trim(),
      alternateMatches: alternates,
      suggestedCategory: (json['suggested_category'] as String?)?.trim(),
      suggestedCleanName: (json['suggested_clean_name'] as String?)?.trim(),
    );
  }
}

class ExtractedInvoiceResult {
  final String? supplierName;
  final String? invoiceDate;
  final double? invoiceTotal;
  final List<String> warnings;
  final List<ExtractedInvoiceItem> items;

  const ExtractedInvoiceResult({
    this.supplierName,
    this.invoiceDate,
    this.invoiceTotal,
    this.warnings = const [],
    this.items = const [],
  });

  factory ExtractedInvoiceResult.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ExtractedInvoiceItem.fromJson)
        .where((item) => item.rawName.isNotEmpty)
        .toList(growable: false);

    final warnings = (json['warnings'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    return ExtractedInvoiceResult(
      supplierName: (json['supplier_name'] as String?)?.trim(),
      invoiceDate: (json['invoice_date'] as String?)?.trim(),
      invoiceTotal: (json['invoice_total'] as num?)?.toDouble(),
      warnings: warnings,
      items: rawItems,
    );
  }
}

class BulkPurchaseDraftLine {
  final ExtractedInvoiceItem extracted;
  final Part? matchedPart;
  final double matchScore;
  final String matchReason;
  final List<Part> alternateParts;
  final String suggestedPartNumber;
  final String suggestedPartName;
  final String? suggestedCategory;
  final double suggestedSellingPrice;
  final bool hasMathMismatch;
  final double? priceDeltaPercent;

  const BulkPurchaseDraftLine({
    required this.extracted,
    this.matchedPart,
    required this.matchScore,
    required this.matchReason,
    this.alternateParts = const [],
    required this.suggestedPartNumber,
    required this.suggestedPartName,
    this.suggestedCategory,
    required this.suggestedSellingPrice,
    required this.hasMathMismatch,
    this.priceDeltaPercent,
  });

  bool get needsAttention =>
      hasMathMismatch ||
      extracted.confidence < 0.8 ||
      (priceDeltaPercent != null && priceDeltaPercent!.abs() >= 10.0);
}

class BulkPurchaseScanDraft {
  final String? supplierName;
  final String? invoiceDate;
  final double? invoiceTotal;
  final List<String> warnings;
  final List<BulkPurchaseDraftLine> lines;

  const BulkPurchaseScanDraft({
    this.supplierName,
    this.invoiceDate,
    this.invoiceTotal,
    this.warnings = const [],
    this.lines = const [],
  });
}

class NewPartBulkSpec {
  final String partNumber;
  final String partName;
  final String? category;
  final double sellingPrice;
  final int lowStockThreshold;

  const NewPartBulkSpec({
    required this.partNumber,
    required this.partName,
    this.category,
    required this.sellingPrice,
    this.lowStockThreshold = 5,
  });
}

class BulkPurchaseLineInput {
  final String? existingPartId;
  final NewPartBulkSpec? newPart;
  final int quantity;
  final double unitCost;
  final bool updateCatalogPurchasePrice;
  final double? updatedSellingPrice;

  const BulkPurchaseLineInput.existing({
    required String partId,
    required this.quantity,
    required this.unitCost,
    this.updateCatalogPurchasePrice = false,
    this.updatedSellingPrice,
  })  : existingPartId = partId,
        newPart = null;

  const BulkPurchaseLineInput.createNew({
    required NewPartBulkSpec this.newPart,
    required this.quantity,
    required this.unitCost,
  })  : existingPartId = null,
        updateCatalogPurchasePrice = false,
        updatedSellingPrice = null;
}

class BulkPurchaseResult {
  final List<Purchase> purchases;
  final List<Part> createdParts;
  final List<Part> updatedParts;

  const BulkPurchaseResult({
    required this.purchases,
    required this.createdParts,
    required this.updatedParts,
  });

  int get totalUnits =>
      purchases.fold<int>(0, (sum, purchase) => sum + purchase.quantity);

  double get totalCost => purchases.fold<double>(
        0.0,
        (sum, purchase) => sum + (purchase.quantity * purchase.purchasePrice),
      );
}
