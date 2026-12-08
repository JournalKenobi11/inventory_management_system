import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/core/feature_gate/entitlement_token.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/feature_gate/feature_key.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/parts/parts.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/purchases/purchases.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('BulkPurchaseScanScreen saves matched and new parts from draft', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final partService = PartService(SqlitePartRepository(db));
    final existingPart = await partService.createPart(
      partNumber: 'brk-cal-1',
      partName: 'pulsar disc brake cylinder',
      category: 'brakes',
      purchasePrice: 900,
      sellingPrice: 1200,
      currentStock: 2,
    );

    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);
    final now = DateTime.now().toUtc();
    final storage = InMemorySecureStorageService();
    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'k1': pub},
      nowProvider: () => now,
    );
    final proToken = await EntitlementTokenVerifier().signForTesting(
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
    await gate.saveEntitlementToken(proToken);

    final draft = BulkPurchaseScanDraft(
      supplierName: 'Metro Auto',
      invoiceTotal: 2500,
      lines: [
        BulkPurchaseDraftLine(
          extracted: ExtractedInvoiceItem(
            rawName: 'FRONT CALIPER ASSY',
            quantity: 2,
            unitCost: 950,
            lineTotal: 1900,
            confidence: 0.94,
            matchedPartId: existingPart.id,
            matchScore: 0.9,
            matchReason: 'semantic_synonym',
          ),
          matchedPart: existingPart,
          matchScore: 0.9,
          matchReason: 'semantic_synonym',
          suggestedPartNumber: 'brk-cal-1',
          suggestedPartName: 'front caliper assy',
          suggestedCategory: 'brakes',
          suggestedSellingPrice: 1200,
          hasMathMismatch: false,
          priceDeltaPercent: 5.5,
        ),
        const BulkPurchaseDraftLine(
          extracted: ExtractedInvoiceItem(
            rawName: 'Castrol Power1 10W30',
            quantity: 2,
            unitCost: 300,
            mrp: 420,
            lineTotal: 600,
            confidence: 0.95,
          ),
          matchedPart: null,
          matchScore: 0,
          matchReason: 'new_part',
          suggestedPartNumber: 'castrol-power1-1',
          suggestedPartName: 'castrol power1 10w30',
          suggestedCategory: 'lubricants',
          suggestedSellingPrice: 420,
          hasMathMismatch: false,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          featureGateServiceProvider.overrideWithValue(gate),
        ],
        child: MaterialApp(
          home: BulkPurchaseScanScreen(initialDraft: draft),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Matched (Synonym AI)'), findsOneWidget);
    expect(find.text('New Part'), findsOneWidget);
    expect(find.text('Save 2 Purchases'), findsOneWidget);

    await tester.tap(find.text('Save 2 Purchases'));
    await tester.pumpAndSettle();

    final updatedExisting = await partService.getPartById(existingPart.id);
    expect(updatedExisting!.currentStock, equals(4));

    final createdOil = await partService.getPartByNumber('castrol-power1-1');
    expect(createdOil, isNotNull);
    expect(createdOil!.currentStock, equals(2));
    expect(createdOil.category, equals('lubricants'));
  });
}
