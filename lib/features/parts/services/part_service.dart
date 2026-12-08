import 'dart:math' as math;

import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/feature_gate/feature_key.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/fuzzy_text_matcher.dart';
import '../../../core/utils/id_generator.dart';
import '../models/part.dart';
import '../models/part_intelligence.dart';
import '../models/part_query.dart';
import '../models/stock_movement.dart';
import '../repositories/interfaces/part_repository.dart';
import '../repositories/interfaces/stock_movement_repository.dart';

class PartService {
  final PartRepository repository;
  final StockMovementRepository? stockMovementRepository;
  final FeatureGateService? featureGate;

  PartService(
    this.repository, [
    this.stockMovementRepository,
    this.featureGate,
  ]);

  Future<Part> createPart({
    required String partNumber,
    required String partName,
    String? category,
    required double purchasePrice,
    required double sellingPrice,
    int currentStock = 0,
    int lowStockThreshold = 5,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
      if (!await featureGate!.isUnlocked(FeatureKey.unlimitedParts)) {
        final count = (await repository.getAll()).length;
        if (count >= FeatureMatrix.freePartLimit) {
          throw FeatureGatedException(
            'Free plan is limited to ${FeatureMatrix.freePartLimit} parts. Upgrade to Pro for unlimited parts.',
          );
        }
      }
    }

    _validatePart(
      partNumber: partNumber,
      partName: partName,
      purchasePrice: purchasePrice,
      sellingPrice: sellingPrice,
      currentStock: currentStock,
      lowStockThreshold: lowStockThreshold,
    );

    final normalizedPartNumber = partNumber.trim().toLowerCase();
    final existing = await repository.getByPartNumber(normalizedPartNumber);

    if (existing != null) {
      throw DuplicatePartNumberException(normalizedPartNumber);
    }

    final part = Part(
      id: IdGenerator.generate(),
      partNumber: normalizedPartNumber,
      partName: partName.trim().toLowerCase(),
      category: _normalizeCategory(category),
      purchasePrice: purchasePrice,
      sellingPrice: sellingPrice,
      currentStock: currentStock,
      lowStockThreshold: lowStockThreshold,
    );

    final created = await repository.create(part);

    if (currentStock > 0 && stockMovementRepository != null) {
      await stockMovementRepository!.create(
        StockMovement(
          id: IdGenerator.generate(),
          partId: created.id,
          quantityChange: currentStock,
          balanceAfter: currentStock,
          movementType: 'initial',
          referenceId: null,
          notes: 'Initial stock on creation',
          createdDate: AppDateUtils.nowIso(),
        ),
      );
    }

    return created;
  }

  Future<Part?> getPartById(String id) {
    return repository.getById(id);
  }

  Future<Part?> getPartByNumber(String partNumber) {
    return repository.getByPartNumber(partNumber.trim().toLowerCase());
  }

  /// Sorts a list of parts according to inventory priority:
  /// 1. Low stock parts first (`currentStock <= lowStockThreshold`).
  /// 2. Among low stock parts, lowest stock first (e.g., 0 stock at the top).
  /// 3. Normal in-stock parts next (`currentStock > lowStockThreshold`), sorted alphabetically by partName.
  List<Part> sortPartsByInventoryPriority(List<Part> parts) {
    return List<Part>.from(parts)..sort(compareByInventoryPriority);
  }

  static const List<String> defaultCategories = [
    'brakes',
    'engine',
    'lubricants',
    'filters',
    'electrical',
    'clutch',
    'suspension',
    'tyres & wheels',
    'cables',
    'hardware',
    'other',
  ];

  /// Extracts unique, sorted non-empty categories from [parts].
  List<String> extractCategories(List<Part> parts) {
    final categories = <String>{};
    for (final part in parts) {
      final normalized = _normalizeCategory(part.category);
      if (normalized != null) {
        categories.add(normalized);
      }
    }
    return categories.toList()..sort();
  }

  /// Combines starter workshop categories with custom categories already used in [parts].
  List<String> getCategorySuggestions(List<Part> parts) {
    final existing = extractCategories(parts);
    final merged = <String>[...defaultCategories];
    for (final category in existing) {
      if (!merged.contains(category)) {
        merged.add(category);
      }
    }
    return merged;
  }

  /// Returns category suggestions starting with the normalized [query].
  /// Returns an empty list when [query] is blank.
  List<String> filterCategorySuggestions(String query, List<Part> parts) {
    final normalized = _normalizeCategory(query);
    if (normalized == null) {
      return const [];
    }
    return getCategorySuggestions(parts)
        .where((category) => category.startsWith(normalized))
        .toList();
  }

  /// Filters and sorts [parts] by the selected brackets, category, and sort option.
  /// When [preserveOrder] is true and [sortBy] is [PartSortOption.lowStockPriority],
  /// the incoming order (e.g. search relevance) is preserved.
  List<Part> filterAndSortParts(
    List<Part> parts, {
    PartSortOption sortBy = PartSortOption.lowStockPriority,
    PartStockBracket stockBracket = PartStockBracket.all,
    PartPriceBracket priceBracket = PartPriceBracket.all,
    String? category,
    bool preserveOrder = false,
  }) {
    final normalizedCategory = _normalizeCategory(category);
    final filtered = parts.where((part) {
      if (!_matchesStockBracket(part, stockBracket)) return false;
      if (!_matchesPriceBracket(part, priceBracket)) return false;
      if (normalizedCategory != null &&
          _normalizeCategory(part.category) != normalizedCategory) {
        return false;
      }
      return true;
    }).toList();

    if (!(preserveOrder && sortBy == PartSortOption.lowStockPriority)) {
      filtered.sort((a, b) => _compareByOption(a, b, sortBy));
    }
    return filtered;
  }

  /// Searches [parts] with typo tolerance, mixed-word-order support, and exact
  /// part-number/spec prioritization.
  List<Part> searchParts(
    List<Part> parts,
    String query, {
    String? category,
  }) {
    final normalizedCategory = _normalizeCategory(category);
    final categoryFiltered = normalizedCategory == null
        ? parts
        : parts
            .where((p) => _normalizeCategory(p.category) == normalizedCategory)
            .toList();

    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return sortPartsByInventoryPriority(categoryFiltered);
    }

    final scored = <({Part part, double score})>[];
    for (final part in categoryFiltered) {
      final score = FuzzyTextMatcher.scoreQueryMatch(
        query: trimmed,
        fields: [
          WeightedTextField(
            text: part.partNumber,
            weight: 1.35,
            isIdentifier: true,
          ),
          WeightedTextField(text: part.partName, weight: 1.2),
          if (part.category != null && part.category!.trim().isNotEmpty)
            WeightedTextField(text: part.category!, weight: 0.8),
        ],
      );
      if (score > 0.0) {
        scored.add((part: part, score: score));
      }
    }

    scored.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      return compareByInventoryPriority(a.part, b.part);
    });

    return scored.map((entry) => entry.part).toList();
  }

  /// Predicts the most likely category for a new part based on existing shop
  /// inventory similarity and starter workshop keyword priors.
  CategoryPrediction? predictCategory({
    required String partName,
    String partNumber = '',
    required List<Part> existingParts,
  }) {
    final trimmedName = partName.trim();
    final trimmedNumber = partNumber.trim();
    if (trimmedName.isEmpty && trimmedNumber.isEmpty) {
      return null;
    }

    final queryText = '$trimmedName $trimmedNumber'.trim();
    final queryTokens = FuzzyTextMatcher.tokenize(queryText);
    if (queryTokens.isEmpty) return null;

    final queryBigrams = _wordBigrams(queryTokens);
    final scores = <String, double>{};
    final shopEvidenceCategories = <String>{};
    final bestMatchedPartByCategory = <String, ({String name, double sim})>{};

    // 1. Shop inventory k-NN + token/bigram evidence (highest authority).
    final categorizedParts = existingParts
        .where((p) => _normalizeCategory(p.category) != null)
        .toList();

    final tokenCategorySet = <String, Set<String>>{};
    for (final part in categorizedParts) {
      final cat = _normalizeCategory(part.category)!;
      for (final token in FuzzyTextMatcher.tokenize(part.partName)) {
        tokenCategorySet.putIfAbsent(token, () => <String>{}).add(cat);
      }
    }

    for (final part in categorizedParts) {
      final cat = _normalizeCategory(part.category)!;
      final sim = FuzzyTextMatcher.phraseSimilarity(trimmedName, part.partName);
      if (sim >= 0.30) {
        final knnVote = sim * sim * 6.0;
        scores[cat] = (scores[cat] ?? 0.0) + knnVote;
        shopEvidenceCategories.add(cat);
        final prev = bestMatchedPartByCategory[cat];
        if (prev == null || sim > prev.sim) {
          bestMatchedPartByCategory[cat] = (name: part.partName, sim: sim);
        }
      }

      final partTokens = FuzzyTextMatcher.tokenize(part.partName);
      final partBigrams = _wordBigrams(partTokens);
      for (final qt in queryTokens) {
        if (qt.length < 2) continue;
        if (partTokens.contains(qt)) {
          final spread = tokenCategorySet[qt]?.length ?? 1;
          final idf = 1.0 / math.sqrt(spread.toDouble());
          scores[cat] = (scores[cat] ?? 0.0) + (1.6 * idf);
          shopEvidenceCategories.add(cat);
        }
      }
      for (final bg in queryBigrams) {
        if (partBigrams.contains(bg)) {
          scores[cat] = (scores[cat] ?? 0.0) + 3.2;
          shopEvidenceCategories.add(cat);
        }
      }
    }

    // 2. Starter workshop priors + viscosity grade detection for cold-start parts.
    if (_viscosityRegex.hasMatch(queryText.toLowerCase())) {
      scores['lubricants'] = (scores['lubricants'] ?? 0.0) + 2.6;
    }

    for (final entry in _starterCategoryBigrams.entries) {
      for (final bg in entry.value) {
        if (queryBigrams.contains(bg)) {
          scores[entry.key] = (scores[entry.key] ?? 0.0) + 3.0;
        }
      }
    }

    for (final entry in _starterCategoryTokens.entries) {
      for (final qt in queryTokens) {
        if (entry.value.contains(qt)) {
          scores[entry.key] = (scores[entry.key] ?? 0.0) + 1.4;
        }
      }
    }

    if (scores.isEmpty) return null;

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    final totalScore =
        ranked.fold<double>(0.0, (sum, entry) => sum + entry.value);
    if (best.value < 1.2 || totalScore <= 0) {
      return null;
    }

    final confidence = (best.value / totalScore).clamp(0.0, 1.0);
    if (confidence < 0.45) {
      return null;
    }

    final fromShop = shopEvidenceCategories.contains(best.key);
    return CategoryPrediction(
      category: best.key,
      confidence: confidence,
      source: fromShop
          ? CategoryPredictionSource.shopHistory
          : CategoryPredictionSource.starterCatalog,
      matchedPartName: bestMatchedPartByCategory[best.key]?.name,
    );
  }

  /// Finds the strongest matching existing catalog part for an imported/scanned line item.
  PartCatalogMatch? findBestCatalogMatch({
    required String rawName,
    String? partNumber,
    required List<Part> existingParts,
  }) {
    if (existingParts.isEmpty) return null;

    final cleanNumber = partNumber?.trim().toLowerCase();
    if (cleanNumber != null && cleanNumber.isNotEmpty) {
      final compactTarget = FuzzyTextMatcher.compact(cleanNumber);
      for (final part in existingParts) {
        if (part.partNumber.trim().toLowerCase() == cleanNumber ||
            (compactTarget.isNotEmpty &&
                FuzzyTextMatcher.compact(part.partNumber) == compactTarget)) {
          return PartCatalogMatch(
            part: part,
            score: 1.0,
            reason: 'exact_part_number',
          );
        }
      }
    }

    final cleanName = rawName.trim();
    if (cleanName.isEmpty) return null;

    Part? bestPart;
    var bestScore = 0.0;
    for (final part in existingParts) {
      final sim = FuzzyTextMatcher.phraseSimilarity(cleanName, part.partName);
      final queryScore = FuzzyTextMatcher.scoreQueryMatch(
        query: cleanName,
        fields: [
          WeightedTextField(text: part.partName, weight: 1.0),
          WeightedTextField(
            text: part.partNumber,
            weight: 1.1,
            isIdentifier: true,
          ),
        ],
      );
      final combined = math.max(sim, (queryScore / 1.5).clamp(0.0, 1.0));
      if (combined > bestScore) {
        bestScore = combined;
        bestPart = part;
      }
    }

    if (bestPart == null || bestScore < 0.52) {
      return null;
    }

    return PartCatalogMatch(
      part: bestPart,
      score: bestScore.clamp(0.0, 1.0),
      reason: 'fuzzy_name',
    );
  }

  bool _matchesStockBracket(Part part, PartStockBracket bracket) {
    switch (bracket) {
      case PartStockBracket.all:
        return true;
      case PartStockBracket.outOfStock:
        return part.currentStock <= 0;
      case PartStockBracket.lowStock:
        return part.currentStock <= part.lowStockThreshold;
      case PartStockBracket.inStock:
        return part.currentStock > part.lowStockThreshold;
    }
  }

  bool _matchesPriceBracket(Part part, PartPriceBracket bracket) {
    switch (bracket) {
      case PartPriceBracket.all:
        return true;
      case PartPriceBracket.under500:
        return part.sellingPrice < 500;
      case PartPriceBracket.from500To2000:
        return part.sellingPrice >= 500 && part.sellingPrice <= 2000;
      case PartPriceBracket.above2000:
        return part.sellingPrice > 2000;
    }
  }

  int _compareByOption(Part a, Part b, PartSortOption option) {
    int cmp = 0;
    switch (option) {
      case PartSortOption.lowStockPriority:
        return compareByInventoryPriority(a, b);
      case PartSortOption.nameAsc:
        cmp = a.partName.toLowerCase().compareTo(b.partName.toLowerCase());
        break;
      case PartSortOption.nameDesc:
        cmp = b.partName.toLowerCase().compareTo(a.partName.toLowerCase());
        break;
      case PartSortOption.sellingPriceAsc:
        cmp = a.sellingPrice.compareTo(b.sellingPrice);
        break;
      case PartSortOption.sellingPriceDesc:
        cmp = b.sellingPrice.compareTo(a.sellingPrice);
        break;
      case PartSortOption.purchasePriceAsc:
        cmp = a.purchasePrice.compareTo(b.purchasePrice);
        break;
      case PartSortOption.purchasePriceDesc:
        cmp = b.purchasePrice.compareTo(a.purchasePrice);
        break;
      case PartSortOption.stockAsc:
        cmp = a.currentStock.compareTo(b.currentStock);
        break;
      case PartSortOption.stockDesc:
        cmp = b.currentStock.compareTo(a.currentStock);
        break;
    }
    if (cmp != 0) return cmp;
    final nameCmp = a.partName.toLowerCase().compareTo(b.partName.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.partNumber.toLowerCase().compareTo(b.partNumber.toLowerCase());
  }

  /// Comparator implementing the inventory priority ordering.
  static int compareByInventoryPriority(Part a, Part b) {
    final aIsLow = a.currentStock <= a.lowStockThreshold;
    final bIsLow = b.currentStock <= b.lowStockThreshold;

    // 1. Low stock parts first
    if (aIsLow && !bIsLow) return -1;
    if (!aIsLow && bIsLow) return 1;

    // 2. Among low stock parts, lowest stock first
    if (aIsLow && bIsLow) {
      final stockCompare = a.currentStock.compareTo(b.currentStock);
      if (stockCompare != 0) return stockCompare;
      final nameCompare =
          a.partName.toLowerCase().compareTo(b.partName.toLowerCase());
      if (nameCompare != 0) return nameCompare;
      return a.partNumber.toLowerCase().compareTo(b.partNumber.toLowerCase());
    }

    // 3. Normal in-stock parts sorted alphabetically by partName
    final nameCompare =
        a.partName.toLowerCase().compareTo(b.partName.toLowerCase());
    if (nameCompare != 0) return nameCompare;
    return a.partNumber.toLowerCase().compareTo(b.partNumber.toLowerCase());
  }

  Future<List<Part>> getAllParts() async {
    final parts = await repository.getAll();
    return sortPartsByInventoryPriority(parts);
  }

  Future<List<Part>> getLowStockParts() async {
    final parts = await repository.getLowStock();
    return sortPartsByInventoryPriority(parts);
  }

  Future<List<StockMovement>> getStockMovements(String partId) async {
    if (stockMovementRepository == null) return [];
    return stockMovementRepository!.getByPartId(partId);
  }

  Future<void> updatePart(Part part) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    _validatePart(
      partNumber: part.partNumber,
      partName: part.partName,
      purchasePrice: part.purchasePrice,
      sellingPrice: part.sellingPrice,
      currentStock: part.currentStock,
      lowStockThreshold: part.lowStockThreshold,
    );

    final normalizedPartNumber = part.partNumber.trim().toLowerCase();
    final existing =
        await repository.getByPartNumber(normalizedPartNumber);

    if (existing != null && existing.id != part.id) {
      throw DuplicatePartNumberException(normalizedPartNumber);
    }

    await repository.update(
      part.copyWith(
        partNumber: normalizedPartNumber,
        partName: part.partName.trim().toLowerCase(),
        category: _normalizeCategory(part.category),
      ),
    );
  }

  Future<void> adjustStock(
    String partId,
    int delta, {
    String movementType = 'adjustment',
    String? referenceId,
    String? notes,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final part = await repository.getById(partId);

    if (part == null) {
      throw NotFoundException('Part', partId);
    }

    final newStock = part.currentStock + delta;

    if (newStock < 0) {
      throw InsufficientStockException(part.partName);
    }

    await repository.adjustStock(partId, delta);

    if (stockMovementRepository != null) {
      await stockMovementRepository!.create(
        StockMovement(
          id: IdGenerator.generate(),
          partId: partId,
          quantityChange: delta,
          balanceAfter: newStock,
          movementType: movementType,
          referenceId: referenceId,
          notes: notes,
          createdDate: AppDateUtils.nowIso(),
        ),
      );
    }
  }

  Future<void> deletePart(String id) async {
    final part = await repository.getById(id);

    if (part == null) {
      throw NotFoundException('Part', id);
    }

    throw UnsupportedError(
      'Part deletion is not supported by PartRepository.',
    );
  }

  void _validatePart({
    required String partNumber,
    required String partName,
    required double purchasePrice,
    required double sellingPrice,
    required int currentStock,
    required int lowStockThreshold,
  }) {
    if (partNumber.trim().isEmpty) {
      throw ValidationException('Part number cannot be empty.');
    }

    if (partName.trim().isEmpty) {
      throw ValidationException('Part name cannot be empty.');
    }

    if (purchasePrice < 0) {
      throw ValidationException('Purchase price cannot be negative.');
    }

    if (sellingPrice < 0) {
      throw ValidationException('Selling price cannot be negative.');
    }

    if (currentStock < 0) {
      throw ValidationException('Current stock cannot be negative.');
    }

    if (lowStockThreshold < 0) {
      throw ValidationException(
        'Low-stock threshold cannot be negative.',
      );
    }
  }

  static final RegExp _viscosityRegex = RegExp(r'\b\d{1,2}w[-]?\d{2}\b');

  static const Map<String, Set<String>> _starterCategoryBigrams = {
    'lubricants': {
      'engine oil',
      'gear oil',
      'fork oil',
      'brake fluid',
      'chain lube',
      'radiator coolant',
      'hydraulic oil',
    },
    'filters': {
      'oil filter',
      'air filter',
      'fuel filter',
      'cabin filter',
      'diesel filter',
    },
    'brakes': {
      'brake pad',
      'brake pads',
      'disc pad',
      'disc pads',
      'brake shoe',
      'brake shoes',
      'brake disc',
      'brake caliper',
      'master cylinder',
    },
    'cables': {
      'clutch cable',
      'brake cable',
      'throttle cable',
      'accelerator cable',
      'choke cable',
      'speedometer cable',
    },
    'clutch': {
      'clutch plate',
      'clutch plates',
      'pressure plate',
      'clutch hub',
    },
    'engine': {
      'spark plug',
      'piston ring',
      'oil seal',
      'timing chain',
    },
    'electrical': {
      'headlight bulb',
      'wiring harness',
      'self motor',
    },
    'suspension': {
      'shock absorber',
      'ball joint',
      'tie rod',
      'fork seal',
    },
  };

  static const Map<String, Set<String>> _starterCategoryTokens = {
    'lubricants': {
      'oil',
      'lube',
      'lubricant',
      'lubricants',
      'grease',
      'coolant',
      'castrol',
      'motul',
      'servo',
      'shell',
      'valvoline',
      'gulf',
      'veedol',
      'power1',
      'activ',
      '4t',
      '2t',
      'dot3',
      'dot4',
    },
    'filters': {
      'filter',
      'filters',
      'strainer',
    },
    'brakes': {
      'brake',
      'brakes',
      'pad',
      'pads',
      'disc',
      'caliper',
      'shoe',
      'shoes',
      'rotor',
      'drum',
      'liner',
    },
    'cables': {
      'cable',
      'cables',
      'accelerator',
      'throttle',
      'choke',
      'speedometer',
    },
    'clutch': {
      'clutch',
      'pressure',
      'flywheel',
    },
    'engine': {
      'piston',
      'rings',
      'gasket',
      'valve',
      'camshaft',
      'crankshaft',
      'carburetor',
      'injector',
      'spark',
      'plug',
      'ngk',
      'tappet',
      'rocker',
      'bearing',
    },
    'electrical': {
      'battery',
      'bulb',
      'headlight',
      'taillight',
      'indicator',
      'horn',
      'relay',
      'fuse',
      'stator',
      'magneto',
      'rectifier',
      'regulator',
      'cdi',
      'wiring',
      'harness',
      'led',
      'amaron',
      'exide',
    },
    'suspension': {
      'shock',
      'shocker',
      'absorber',
      'strut',
      'monoshock',
      'steering',
      'gabriel',
      'monroe',
    },
    'tyres & wheels': {
      'tyre',
      'tyres',
      'tire',
      'tires',
      'tube',
      'rim',
      'alloy',
      'spoke',
      'tubeless',
      'mrf',
      'ceat',
      'apollo',
      'michelin',
    },
    'hardware': {
      'bolt',
      'bolts',
      'nut',
      'nuts',
      'screw',
      'washer',
      'clamp',
      'rivet',
      'stud',
      'bracket',
      'fastener',
    },
  };

  Set<String> _wordBigrams(List<String> tokens) {
    final result = <String>{};
    for (var i = 0; i < tokens.length - 1; i++) {
      result.add('${tokens[i]} ${tokens[i + 1]}');
    }
    return result;
  }

  String? _normalizeCategory(String? category) {
    final value = category?.trim().toLowerCase();

    if (value == null || value.isEmpty) {
      return null;
    }

    return value;
  }
}