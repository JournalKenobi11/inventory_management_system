import '../../parts/parts.dart';

class PartSuggestion {
  final Part part;
  final double score;
  final String reason;

  const PartSuggestion({
    required this.part,
    required this.score,
    required this.reason,
  });
}

class LabourSuggestion {
  final String description;
  final double suggestedCharge;
  final int occurrences;
  final String reason;

  const LabourSuggestion({
    required this.description,
    required this.suggestedCharge,
    required this.occurrences,
    required this.reason,
  });
}

class SmartBillSuggestions {
  final List<PartSuggestion> parts;
  final List<LabourSuggestion> labour;

  const SmartBillSuggestions({
    this.parts = const [],
    this.labour = const [],
  });

  const SmartBillSuggestions.empty()
      : parts = const [],
        labour = const [];

  bool get isEmpty => parts.isEmpty && labour.isEmpty;
}
