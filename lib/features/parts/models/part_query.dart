enum PartSortOption {
  lowStockPriority('Low Stock First'),
  nameAsc('Name (A → Z)'),
  nameDesc('Name (Z → A)'),
  sellingPriceAsc('Selling Price (Low → High)'),
  sellingPriceDesc('Selling Price (High → Low)'),
  purchasePriceAsc('Cost Price (Low → High)'),
  purchasePriceDesc('Cost Price (High → Low)'),
  stockAsc('Stock (Low → High)'),
  stockDesc('Stock (High → Low)');

  const PartSortOption(this.label);

  final String label;
}

enum PartStockBracket {
  all('All Stock'),
  outOfStock('Out of Stock (0)'),
  lowStock('Low Stock'),
  inStock('In Stock');

  const PartStockBracket(this.label);

  final String label;
}

enum PartPriceBracket {
  all('Any Price'),
  under500('Under ₹500'),
  from500To2000('₹500 – ₹2,000'),
  above2000('Above ₹2,000');

  const PartPriceBracket(this.label);

  final String label;
}
