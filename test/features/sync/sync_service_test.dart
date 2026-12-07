import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventory_management_system/core/database/drift_transaction_runner.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/feature_gate/entitlement_token.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/feature_gate/feature_key.dart';
import 'package:inventory_management_system/core/network/api_client.dart';
import 'package:inventory_management_system/core/network/connectivity_service.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/billing/billing.dart';
import 'package:inventory_management_system/features/billing/repositories/sqlite/sqlite_invoice_repository.dart';
import 'package:inventory_management_system/features/billing/repositories/sqlite/sqlite_service_part_repository.dart';
import 'package:inventory_management_system/features/billing/repositories/sqlite/sqlite_service_repository.dart';
import 'package:inventory_management_system/features/customers/customers.dart';
import 'package:inventory_management_system/features/customers/repositories/sqlite/sqlite_customer_repository.dart';
import 'package:inventory_management_system/features/parts/parts.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/sync/sync.dart';

void main() {
  late AppDatabase database;
  late SqliteSyncRepository syncRepo;

  setUp(() {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    syncRepo = SqliteSyncRepository(database);
  });

  tearDown(() async {
    await database.close();
  });

  test('editBill writes ONE atomic BILL_UPDATED mutation to sync_outbox', () async {
    final customerService = CustomerService(SqliteCustomerRepository(database));
    final partService = PartService(SqlitePartRepository(database));
    final billingService = BillingService(
      SqliteServiceRepository(database),
      SqliteServicePartRepository(database),
      SqliteInvoiceRepository(database),
      customerService,
      partService,
      DriftTransactionRunner(database),
      ({
        required String entityType,
        required String entityId,
        required String operation,
        required Map<String, dynamic> payload,
      }) =>
          syncRepo.enqueueMutation(
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        payload: payload,
      ),
    );

    final customer = await customerService.createCustomer(
      name: 'Suresh',
      mobile: '9988776655',
    );
    final part = await partService.createPart(
      partNumber: 'SP-01',
      partName: 'Spark Plug',
      purchasePrice: 100,
      sellingPrice: 150,
      currentStock: 10,
    );

    final invoice = await billingService.billService(
      customerId: customer.id,
      problemDesc: 'Tune up',
      labourCharge: 200,
      partsUsed: [ServicePartInput(partId: part.id, quantity: 2)],
    );

    await billingService.editBill(
      invoiceId: invoice.id,
      customerId: customer.id,
      problemDesc: 'Tune up updated',
      labourCharge: 250,
      partsUsed: [ServicePartInput(partId: part.id, quantity: 3)],
    );

    final outbox = await syncRepo.getPendingMutations();
    expect(outbox.length, 2);
    expect(outbox[0].operation, 'BILL_CREATED');
    expect(outbox[1].operation, 'BILL_UPDATED');
    expect(outbox[1].entityType, 'bill_bundle');
    expect((outbox[1].payload['serviceParts'] as List).length, 1);
  });

  test('syncNow pushes outbox, pulls delta, and preserves outbox on 401 DEVICE_SESSION_REPLACED', () async {
    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);
    final storage = InMemorySecureStorageService();
    final now = DateTime.now().toUtc();
    final token = await EntitlementTokenVerifier().signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 's1',
        deviceId: 'd1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-1': pub},
    );
    await gate.saveEntitlementToken(token);

    await syncRepo.enqueueMutation(
      entityType: 'customer',
      entityId: 'c1',
      operation: 'upsert',
      payload: {'id': 'c1', 'name': 'Test', 'mobile': '9999999999'},
    );

    bool returnReplaced = false;
    final mockHttp = MockClient((request) async {
      if (returnReplaced) {
        return http.Response(
          jsonEncode({
            'code': 'DEVICE_SESSION_REPLACED',
            'detail': 'Logged in elsewhere',
          }),
          401,
        );
      }
      if (request.url.path.endsWith('/sync/push')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final mutations = body['mutations'] as List;
        return http.Response(
          jsonEncode({
            'acked_mutation_ids':
                mutations.map((m) => (m as Map)['mutation_id']).toList(),
            'latest_seq': 10,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/sync/pull')) {
        return http.Response(
          jsonEncode({
            'sync_epoch': 1,
            'next_seq': 10,
            'has_more': false,
            'changes': {
              'customers': [
                {
                  'id': 'c-remote',
                  'name': 'Remote Customer',
                  'mobile': '9123456789',
                  'createdDate': now.toIso8601String(),
                },
              ],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final apiClient = ApiClient(
      httpClient: mockHttp,
      getAccessToken: () async => 'jwt',
      getDeviceId: () async => 'd1',
    );
    final syncService = SyncService(
      syncRepository: syncRepo,
      apiClient: apiClient,
      connectivityService: StaticConnectivityService(online: true),
      featureGate: gate,
    );

    final result = await syncService.syncNow();
    expect(result.pushedCount, 1);
    expect(result.pulledCount, 1);
    expect(await syncRepo.getPendingCount(), 0);
    expect(await syncRepo.getLastPulledSeq(), 10);

    // Enqueue another mutation, then simulate 401 DEVICE_SESSION_REPLACED
    await syncRepo.enqueueMutation(
      entityType: 'customer',
      entityId: 'c2',
      operation: 'upsert',
      payload: {'id': 'c2'},
    );
    returnReplaced = true;
    await expectLater(
      () => syncService.syncNow(),
      throwsA(isA<DeviceSessionReplacedException>()),
    );
    // Stranded outbox must be preserved!
    expect(await syncRepo.getPendingCount(), 1);
  });

  test('SyncService never wipes local data on sync_epoch mismatch when outbox has pending mutations', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final syncRepo = SqliteSyncRepository(db);
    await db.into(db.customers).insert(
          CustomersCompanion.insert(
            id: 'c-keep',
            name: 'Local Customer',
            mobile: '9876543210',
            createdDate: '2026-12-01T00:00:00Z',
          ),
        );
    await syncRepo.enqueueMutation(
      entityType: 'customer',
      entityId: 'c-keep',
      operation: 'upsert',
      payload: {'id': 'c-keep'},
    );

    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);
    final now = DateTime.now().toUtc();
    final token = await EntitlementTokenVerifier().signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 's1',
        deviceId: 'd1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    final storage = InMemorySecureStorageService();
    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-1': pub},
      nowProvider: () => now,
    );
    await gate.saveEntitlementToken(token);

    int pushAttempts = 0;
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/sync/push')) {
        pushAttempts++;
        if (pushAttempts == 1) {
          return http.Response(
            jsonEncode({'code': 'EPOCH_MISMATCH', 'sync_epoch': 2}),
            409,
          );
        }
        return http.Response(
          jsonEncode({
            'acked_mutation_ids': [
              (jsonDecode(request.body)['mutations'] as List).first['mutation_id'],
            ],
            'latest_seq': 1,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/sync/pull')) {
        return http.Response(
          jsonEncode({
            'sync_epoch': 2,
            'next_seq': 1,
            'has_more': false,
            'changes': {},
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final syncService = SyncService(
      syncRepository: syncRepo,
      apiClient: ApiClient(
        httpClient: mockHttp,
        getAccessToken: () async => 'jwt',
        getDeviceId: () async => 'd1',
      ),
      connectivityService: StaticConnectivityService(online: true),
      featureGate: gate,
    );

    final res = await syncService.syncNow();
    expect(res.pushedCount, 1);
    expect(res.syncEpoch, 2);
    expect((await db.select(db.customers).get()).length, 1);
  });

  test('restoreFromCloud pushes pending outbox first, resets local seq, and pulls all changes', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final syncRepo = SqliteSyncRepository(db);
    await db.into(db.customers).insert(
          CustomersCompanion.insert(
            id: 'c-local',
            name: 'Local Customer',
            mobile: '9999900000',
            createdDate: '2026-12-03T10:00:00.000Z',
          ),
        );
    await syncRepo.enqueueMutation(
      entityType: 'customer',
      entityId: 'c-local',
      operation: 'upsert',
      payload: {'id': 'c-local'},
    );
    await syncRepo.setLastPulledSeq(42);

    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);
    final now = DateTime.now().toUtc();
    final token = await EntitlementTokenVerifier().signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 's1',
        deviceId: 'd1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    final storage = InMemorySecureStorageService();
    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-1': pub},
      nowProvider: () => now,
    );
    await gate.saveEntitlementToken(token);

    String? requestedAfterSeq;
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/sync/push')) {
        return http.Response(
          jsonEncode({
            'acked_mutation_ids': [
              (jsonDecode(request.body)['mutations'] as List).first['mutation_id'],
            ],
            'latest_seq': 43,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/sync/pull')) {
        requestedAfterSeq = request.url.queryParameters['after_seq'];
        return http.Response(
          jsonEncode({
            'sync_epoch': 1,
            'next_seq': 43,
            'has_more': false,
            'changes': {
              'customers': [
                {
                  'id': 'c-cloud',
                  'name': 'Cloud Customer',
                  'mobile': '8888877777',
                  'vehicleName': 'City',
                  'createdDate': '2026-12-03T10:05:00.000Z',
                },
              ],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final syncService = SyncService(
      syncRepository: syncRepo,
      apiClient: ApiClient(
        httpClient: mockHttp,
        getAccessToken: () async => 'jwt',
        getDeviceId: () async => 'd1',
      ),
      connectivityService: StaticConnectivityService(online: true),
      featureGate: gate,
    );

    final res = await syncService.restoreFromCloud();
    expect(res.pushedCount, 1);
    expect(res.pulledCount, 1);
    expect(requestedAfterSeq, '0');
    final customers = await db.select(db.customers).get();
    expect(customers.map((c) => c.id), ['c-cloud']);
  });

  test('applyRemoteChanges remaps conflicting parts.part_number and invoices.invoice_number cleanly', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final syncRepo = SqliteSyncRepository(db);

    await db.into(db.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-1',
            name: 'Cust',
            mobile: '9999988888',
            createdDate: '2026-12-03T10:00:00.000Z',
          ),
        );
    await db.into(db.parts).insert(
          PartsCompanion.insert(
            id: 'local-part-uuid',
            partNumber: 'PRT-OIL-01',
            partName: 'Old Local Oil',
            purchasePrice: 100.0,
            sellingPrice: 200.0,
          ),
        );
    await db.into(db.purchases).insert(
          PurchasesCompanion.insert(
            id: 'pur-1',
            partId: 'local-part-uuid',
            quantity: 5,
            purchasePrice: 100.0,
            purchaseDate: '2026-12-03T10:00:00.000Z',
          ),
        );
    await db.into(db.serviceJobs).insert(
          ServiceJobsCompanion.insert(
            id: 'srv-1',
            customerId: 'cust-1',
            serviceDate: '2026-12-03T10:00:00.000Z',
            invoiceId: const Value('local-inv-uuid'),
          ),
        );
    await db.into(db.serviceParts).insert(
          ServicePartsCompanion.insert(
            id: 'sp-1',
            serviceId: 'srv-1',
            partId: 'local-part-uuid',
            quantity: 1,
            priceEach: 200.0,
          ),
        );
    await db.into(db.stockMovements).insert(
          StockMovementsCompanion.insert(
            id: 'sm-1',
            partId: 'local-part-uuid',
            quantityChange: -1,
            balanceAfter: 4,
            movementType: 'sale',
            createdDate: '2026-12-03T10:00:00.000Z',
          ),
        );
    await db.into(db.invoices).insert(
          InvoicesCompanion.insert(
            id: 'local-inv-uuid',
            invoiceNumber: 1,
            serviceId: 'srv-1',
            totalAmount: 200.0,
            createdDate: '2026-12-03T10:00:00.000Z',
          ),
        );

    final applied = await syncRepo.applyRemoteChanges({
      'parts': [
        {
          'id': 'server-part-uuid',
          'partNumber': 'PRT-OIL-01',
          'partName': 'Server Engine Oil',
          'purchasePrice': 120.0,
          'sellingPrice': 240.0,
          'currentStock': 10,
        },
      ],
      'invoices': [
        {
          'id': 'server-inv-uuid',
          'invoiceNumber': 1,
          'serviceId': 'srv-1',
          'totalAmount': 240.0,
          'createdDate': '2026-12-03T10:00:00.000Z',
        },
      ],
    });

    expect(applied, 2);

    final parts = await db.select(db.parts).get();
    expect(parts.length, 1);
    expect(parts.first.id, 'server-part-uuid');
    expect(parts.first.partNumber, 'prt-oil-01');
    expect(parts.first.partName, 'server engine oil');

    final purchases = await db.select(db.purchases).get();
    expect(purchases.single.partId, 'server-part-uuid');

    final serviceParts = await db.select(db.serviceParts).get();
    expect(serviceParts.single.partId, 'server-part-uuid');

    final movements = await db.select(db.stockMovements).get();
    expect(movements.single.partId, 'server-part-uuid');

    final invoices = await db.select(db.invoices).get();
    expect(invoices.length, 1);
    expect(invoices.first.id, 'server-inv-uuid');

    final serviceJobs = await db.select(db.serviceJobs).get();
    expect(serviceJobs.single.invoiceId, 'server-inv-uuid');
  });
}
