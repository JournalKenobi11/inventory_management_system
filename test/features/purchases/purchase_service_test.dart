import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/database/drift_transaction_runner.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/feature_gate/entitlement_token.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/feature_gate/feature_key.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/parts/parts.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_stock_movement_repository.dart';
import 'package:inventory_management_system/features/purchases/purchases.dart';
import 'package:inventory_management_system/features/purchases/repositories/sqlite/sqlite_purchase_repository.dart';

class _FakeInvoiceScanRepo implements PurchaseInvoiceScanRepository {
  final ExtractedInvoiceResult result;
  _FakeInvoiceScanRepo(this.result);

  @override
  Future<ExtractedInvoiceResult> extractFromInvoiceImage({
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    return result;
  }
}

void main() {
  late AppDatabase database;
  late SqlitePartRepository partRepository;
  late PartService partService;
  late SqlitePurchaseRepository purchaseRepository;
  late PurchaseService purchaseService;

  setUp(() {
    database = AppDatabase.forTesting(
      NativeDatabase.memory(),
    );

    partRepository = SqlitePartRepository(database);
    partService = PartService(partRepository);

    purchaseRepository = SqlitePurchaseRepository(database);

    purchaseService = PurchaseService(
      purchaseRepository,
      partService,
      DriftTransactionRunner(database),
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('records purchase and increases stock', () async {
    final part = await partService.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
      currentStock: 10,
      lowStockThreshold: 5,
    );

    final purchase = await purchaseService.recordPurchase(
      partId: part.id,
      quantity: 5,
      price: 480.0,
    );

    expect(purchase.partId, equals(part.id));
    expect(purchase.quantity, equals(5));
    expect(purchase.purchasePrice, equals(480.0));

    final updatedPart = await partService.getPartById(part.id);

    expect(updatedPart, isNotNull);
    expect(updatedPart!.currentStock, equals(15));

    final purchases =
        await purchaseService.getPurchasesByPartId(part.id);

    expect(purchases, hasLength(1));
    expect(purchases.first.quantity, equals(5));
  });

  test('rejects zero quantity', () async {
    final part = await partService.createPart(
      partNumber: 'OIL-001',
      partName: 'Engine Oil',
      purchasePrice: 300.0,
      sellingPrice: 450.0,
    );

    expect(
      () => purchaseService.recordPurchase(
        partId: part.id,
        quantity: 0,
        price: 300.0,
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('rejects negative quantity', () async {
    final part = await partService.createPart(
      partNumber: 'FLT-001',
      partName: 'Air Filter',
      purchasePrice: 200.0,
      sellingPrice: 350.0,
    );

    expect(
      () => purchaseService.recordPurchase(
        partId: part.id,
        quantity: -1,
        price: 200.0,
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('rejects negative purchase price', () async {
    final part = await partService.createPart(
      partNumber: 'SPK-001',
      partName: 'Spark Plug',
      purchasePrice: 100.0,
      sellingPrice: 180.0,
    );

    expect(
      () => purchaseService.recordPurchase(
        partId: part.id,
        quantity: 2,
        price: -100.0,
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('rejects purchase for a non-existent part', () async {
    expect(
      () => purchaseService.recordPurchase(
        partId: 'non-existent-part',
        quantity: 2,
        price: 100.0,
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('records purchase and updates stock consistently', () async {
    final part = await partService.createPart(
      partNumber: 'BAT-001',
      partName: 'Battery',
      purchasePrice: 2500.0,
      sellingPrice: 3200.0,
      currentStock: 2,
    );

    final purchase = await purchaseService.recordPurchase(
      partId: part.id,
      quantity: 3,
      price: 2400.0,
    );

    final updatedPart = await partService.getPartById(part.id);
    final purchases =
        await purchaseService.getPurchasesByPartId(part.id);

    expect(purchase.id, isNotEmpty);
    expect(updatedPart!.currentStock, equals(5));
    expect(purchases, hasLength(1));
  });

  test('recordBulkPurchases creates new parts, updates existing parts, and rolls back on failure', () async {
    final stockRepo = SqliteStockMovementRepository(database);
    final trackedPartService = PartService(partRepository, stockRepo);
    final mutations = <Map<String, dynamic>>[];

    final bulkService = PurchaseService(
      purchaseRepository,
      trackedPartService,
      DriftTransactionRunner(database),
      ({
        required String entityType,
        required String entityId,
        required String operation,
        required Map<String, dynamic> payload,
      }) async {
        mutations.add({'entityType': entityType, 'entityId': entityId});
      },
    );

    final existingPart = await trackedPartService.createPart(
      partNumber: 'BRK-CAL-1',
      partName: 'pulsar disc brake cylinder',
      category: 'brakes',
      purchasePrice: 900.0,
      sellingPrice: 1200.0,
      currentStock: 2,
    );

    final result = await bulkService.recordBulkPurchases(
      [
        BulkPurchaseLineInput.existing(
          partId: existingPart.id,
          quantity: 3,
          unitCost: 950.0,
          updateCatalogPurchasePrice: true,
        ),
        const BulkPurchaseLineInput.createNew(
          newPart: NewPartBulkSpec(
            partNumber: 'CAS-10W30',
            partName: 'castrol power1 10w30',
            category: 'lubricants',
            sellingPrice: 430.0,
          ),
          quantity: 6,
          unitCost: 310.0,
        ),
      ],
      supplierName: 'ABC Auto',
    );

    expect(result.purchases, hasLength(2));
    expect(result.createdParts, hasLength(1));
    expect(result.updatedParts, hasLength(1));
    expect(result.totalUnits, equals(9));

    final refreshedExisting =
        await trackedPartService.getPartById(existingPart.id);
    expect(refreshedExisting!.currentStock, equals(5));
    expect(refreshedExisting.purchasePrice, equals(950.0));

    final newPart = await trackedPartService.getPartByNumber('cas-10w30');
    expect(newPart, isNotNull);
    expect(newPart!.currentStock, equals(6));
    expect(newPart.category, equals('lubricants'));

    final newPartMovements =
        await trackedPartService.getStockMovements(newPart.id);
    expect(newPartMovements, hasLength(1));
    expect(newPartMovements.first.movementType, equals('purchase'));
    expect(newPartMovements.first.quantityChange, equals(6));

    // Rollback atomicity test: 2nd line fails -> 1st line stock must NOT change
    await expectLater(
      () => bulkService.recordBulkPurchases([
        BulkPurchaseLineInput.existing(
          partId: existingPart.id,
          quantity: 4,
          unitCost: 950.0,
        ),
        const BulkPurchaseLineInput.existing(
          partId: 'missing-part-id',
          quantity: 2,
          unitCost: 100.0,
        ),
      ]),
      throwsA(isA<NotFoundException>()),
    );

    final afterRollback = await trackedPartService.getPartById(existingPart.id);
    expect(afterRollback!.currentStock, equals(5));
  });

  test('scanSupplierInvoice enforces Pro gate and hydrates semantic + local matches', () async {
    final existingBrake = await partService.createPart(
      partNumber: 'BRK-CAL-1',
      partName: 'pulsar disc brake cylinder',
      category: 'brakes',
      purchasePrice: 900.0,
      sellingPrice: 1200.0,
      currentStock: 1,
    );

    final fakeExtracted = ExtractedInvoiceResult(
      supplierName: 'Metro Spares',
      invoiceTotal: 3760.0,
      items: [
        ExtractedInvoiceItem(
          rawName: 'FRONT CALIPER ASSY PULSAR',
          quantity: 2,
          unitCost: 950.0,
          lineTotal: 1900.0,
          confidence: 0.94,
          matchedPartId: existingBrake.id,
          matchScore: 0.89,
          matchReason: 'semantic_synonym',
        ),
        const ExtractedInvoiceItem(
          rawName: 'Castrol Power1 10W30',
          quantity: 6,
          unitCost: 310.0,
          mrp: 420.0,
          lineTotal: 1860.0,
          confidence: 0.96,
        ),
      ],
    );

    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final pubBytes = (await keyPair.extractPublicKey()).bytes;
    final verifier = EntitlementTokenVerifier();
    final now = DateTime.now().toUtc();

    final storage = InMemorySecureStorageService();
    final gateWithBase64 = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'k1': base64Encode(pubBytes)},
      nowProvider: () => now,
    );

    final freeToken = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'k1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 's1',
        deviceId: 'd1',
        tier: SubscriptionTier.free,
        status: 'active',
        features: {FeatureKey.corePos},
        maxParts: 50,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    await gateWithBase64.saveEntitlementToken(freeToken);

    final gatedService = PurchaseService(
      purchaseRepository,
      partService,
      DriftTransactionRunner(database),
      null,
      gateWithBase64,
      _FakeInvoiceScanRepo(fakeExtracted),
    );

    expect(await gatedService.isInvoiceScanUnlocked(), isFalse);
    await expectLater(
      () => gatedService.scanSupplierInvoice(
        imageBytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/jpeg',
      ),
      throwsA(isA<FeatureGatedException>()),
    );

    final proToken = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'k1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 's1',
        deviceId: 'd1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync, FeatureKey.invoiceScan},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    await gateWithBase64.saveEntitlementToken(proToken);

    expect(await gatedService.isInvoiceScanUnlocked(), isTrue);
    final draft = await gatedService.scanSupplierInvoice(
      imageBytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/jpeg',
    );

    expect(draft.lines, hasLength(2));
    expect(draft.lines[0].matchedPart?.id, equals(existingBrake.id));
    expect(draft.lines[0].matchReason, equals('semantic_synonym'));
    expect(draft.lines[1].matchedPart, isNull);
    expect(draft.lines[1].suggestedCategory, equals('lubricants'));
  });
}