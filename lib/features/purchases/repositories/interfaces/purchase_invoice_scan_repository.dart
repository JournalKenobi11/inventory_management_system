import 'dart:typed_data';

import '../../models/bulk_purchase_models.dart';

abstract class PurchaseInvoiceScanRepository {
  Future<ExtractedInvoiceResult> extractFromInvoiceImage({
    required Uint8List imageBytes,
    required String mimeType,
  });
}
