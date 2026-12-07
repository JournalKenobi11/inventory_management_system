class LabourEntry {
  final String description;
  final double charge;
  final bool isOutsourced;
  final double cost;
  final String? vendorName;

  const LabourEntry({
    required this.description,
    required this.charge,
    this.isOutsourced = false,
    this.cost = 0.0,
    this.vendorName,
  });

  double get margin => charge - cost;

  Map<String, dynamic> toJson() => {
        'description': description,
        'charge': charge,
        if (isOutsourced) 'isOutsourced': true,
        if (cost > 0) 'cost': cost,
        if (vendorName != null && vendorName!.trim().isNotEmpty)
          'vendorName': vendorName!.trim(),
      };

  factory LabourEntry.fromJson(Map<String, dynamic> json) => LabourEntry(
        description: json['description'] as String? ?? '',
        charge: (json['charge'] as num?)?.toDouble() ?? 0.0,
        isOutsourced: json['isOutsourced'] as bool? ?? false,
        cost: (json['cost'] as num?)?.toDouble() ?? 0.0,
        vendorName: json['vendorName'] as String?,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LabourEntry &&
          runtimeType == other.runtimeType &&
          description == other.description &&
          charge == other.charge &&
          isOutsourced == other.isOutsourced &&
          cost == other.cost &&
          vendorName == other.vendorName;

  @override
  int get hashCode =>
      Object.hash(description, charge, isOutsourced, cost, vendorName);

  @override
  String toString() =>
      'LabourEntry(description: $description, charge: $charge, isOutsourced: $isOutsourced, cost: $cost, vendorName: $vendorName)';
}
