import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/connectivity_service.dart';
import '../../models/bulk_purchase_models.dart';
import '../interfaces/purchase_invoice_scan_repository.dart';

class ApiPurchaseInvoiceScanRepository
    implements PurchaseInvoiceScanRepository {
  final ApiClient apiClient;
  final ConnectivityService? connectivityService;

  ApiPurchaseInvoiceScanRepository({
    required this.apiClient,
    this.connectivityService,
  });

  @override
  Future<ExtractedInvoiceResult> extractFromInvoiceImage({
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    if (connectivityService != null &&
        !await connectivityService!.isOnline()) {
      throw NetworkRequiredException(
        'Internet connection is required to scan supplier invoices.',
      );
    }

    final response = await apiClient.post(
      '/purchases/extract-invoice',
      body: {
        'image_base64': base64Encode(imageBytes),
        'mime_type': mimeType,
      },
      timeout: const Duration(seconds: 60),
    );

    return ExtractedInvoiceResult.fromJson(response);
  }
}
