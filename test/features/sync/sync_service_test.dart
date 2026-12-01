import 'dart:convert';

import 'package:cryptography/cryptography.dart';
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
      getDeviceSecret: () async => 'sec',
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
}
