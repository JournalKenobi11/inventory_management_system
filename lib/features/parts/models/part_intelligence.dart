import 'part.dart';

enum CategoryPredictionSource {
  shopHistory,
  starterCatalog,
}

class CategoryPrediction {
  final String category;
  final double confidence;
  final CategoryPredictionSource source;
  final String? matchedPartName;

  const CategoryPrediction({
    required this.category,
    required this.confidence,
    required this.source,
    this.matchedPartName,
  });
}

class PartCatalogMatch {
  final Part part;
  final double score;
  final String reason;

  const PartCatalogMatch({
    required this.part,
    required this.score,
    required this.reason,
  });
}
