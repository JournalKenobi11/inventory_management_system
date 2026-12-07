import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../core/utils/id_generator.dart';
import '../../../../database/app_database.dart';
import '../../models/sync_models.dart';
import '../interfaces/sync_repository.dart';

class SqliteSyncRepository implements SyncRepository {
  static const String _lastPulledSeqKey = 'last_pulled_seq';
  static const String _syncEpochKey = 'sync_epoch';
  static const String _lastSyncAtKey = 'last_sync_at';

  final AppDatabase database;

  SqliteSyncRepository(this.database);

  @override
  Future<void> enqueueMutation({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
  }) async {
    await database.into(database.syncOutbox).insert(
          SyncOutboxCompanion.insert(
            id: IdGenerator.generate(),
            entityType: entityType,
            entityId: entityId,
            operation: operation,
            payloadJson: jsonEncode(payload),
            createdAt: AppDateUtils.nowIso(),
          ),
        );
  }

  @override
  Future<List<SyncMutation>> getPendingMutations({int limit = 100}) async {
    final query = database.select(database.syncOutbox)
      ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
      ..limit(limit);
    final rows = await query.get();
    return rows.map((r) {
      final decoded = jsonDecode(r.payloadJson);
      return SyncMutation(
        id: r.id,
        entityType: r.entityType,
        entityId: r.entityId,
        operation: r.operation,
        payload: decoded is Map<String, dynamic>
            ? decoded
            : Map<String, dynamic>.from(decoded as Map),
        createdAt: r.createdAt,
        retryCount: r.retryCount,
        lastError: r.lastError,
      );
    }).toList();
  }

  @override
  Future<int> getPendingCount() async {
    final rows = await database.select(database.syncOutbox).get();
    return rows.length;
  }

  @override
  Future<void> deleteMutations(List<String> mutationIds) async {
    if (mutationIds.isEmpty) return;
    await (database.delete(database.syncOutbox)
          ..where((t) => t.id.isIn(mutationIds)))
        .go();
  }

  @override
  Future<void> markMutationError(String mutationId, String error) async {
    final existing = await (database.select(database.syncOutbox)
          ..where((t) => t.id.equals(mutationId)))
        .getSingleOrNull();
    if (existing == null) return;
    await (database.update(database.syncOutbox)
          ..where((t) => t.id.equals(mutationId)))
        .write(
      SyncOutboxCompanion(
        retryCount: Value(existing.retryCount + 1),
        lastError: Value(error),
      ),
    );
  }

  @override
  Future<int> getLastPulledSeq() async {
    final raw = await _getState(_lastPulledSeqKey);
    return int.tryParse(raw ?? '') ?? 0;
  }

  @override
  Future<void> setLastPulledSeq(int seq) =>
      _setState(_lastPulledSeqKey, seq.toString());

  @override
  Future<int> getSyncEpoch() async {
    final raw = await _getState(_syncEpochKey);
    return int.tryParse(raw ?? '') ?? 1;
  }

  @override
  Future<void> setSyncEpoch(int epoch) =>
      _setState(_syncEpochKey, epoch.toString());

  @override
  Future<String?> getLastSyncAt() => _getState(_lastSyncAtKey);

  @override
  Future<void> setLastSyncAt(String isoTimestamp) =>
      _setState(_lastSyncAtKey, isoTimestamp);

  Future<String?> _getState(String key) async {
    final row = await (database.select(database.syncState)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> _setState(String key, String value) async {
    await database.into(database.syncState).insertOnConflictUpdate(
          SyncStateCompanion.insert(key: key, value: value),
        );
  }

  @override
  Future<int> applyRemoteChanges(
    Map<String, List<Map<String, dynamic>>> changes,
  ) async {
    int applied = 0;

    await database.transaction(() async {
      // Dependency order: customers -> parts -> purchases -> serviceJobs ->
      // serviceParts -> invoices -> stockMovements -> expenses -> employees ->
      // salaryPayments -> attendances -> counters -> shopSettings
      for (final c in changes['customers'] ?? const []) {
        await database.into(database.customers).insertOnConflictUpdate(
              CustomersCompanion.insert(
                id: c['id'] as String,
                name: c['name'] as String,
                mobile: c['mobile'] as String,
                vehicleName: Value(c['vehicleName'] as String?),
                createdDate: c['createdDate'] as String,
                updatedAt: Value(c['updatedAt'] as String? ?? ''),
                isDeleted: Value(c['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final p in changes['parts'] ?? const []) {
        await _upsertPartRemappingUnique(p);
        applied++;
      }

      for (final pu in changes['purchases'] ?? const []) {
        await database.into(database.purchases).insertOnConflictUpdate(
              PurchasesCompanion.insert(
                id: pu['id'] as String,
                partId: pu['partId'] as String,
                quantity: (pu['quantity'] as num).toInt(),
                purchasePrice: (pu['purchasePrice'] as num).toDouble(),
                purchaseDate: pu['purchaseDate'] as String,
                updatedAt: Value(pu['updatedAt'] as String? ?? ''),
                isDeleted: Value(pu['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final sj in changes['serviceJobs'] ?? const []) {
        await database.into(database.serviceJobs).insertOnConflictUpdate(
              ServiceJobsCompanion.insert(
                id: sj['id'] as String,
                customerId: sj['customerId'] as String,
                problemDesc: Value(sj['problemDesc'] as String?),
                labourCharge:
                    Value((sj['labourCharge'] as num?)?.toDouble() ?? 0.0),
                serviceDate: sj['serviceDate'] as String,
                invoiceId: Value(sj['invoiceId'] as String?),
                serviceReport: Value(sj['serviceReport'] as String?),
                labourEntries: Value(sj['labourEntries'] as String?),
                status: Value(sj['status'] as String? ?? 'completed'),
                advanceAmount:
                    Value((sj['advanceAmount'] as num?)?.toDouble() ?? 0.0),
                advancePaymentMode: Value(sj['advancePaymentMode'] as String?),
                advanceNotes: Value(sj['advanceNotes'] as String?),
                updatedAt: Value(sj['updatedAt'] as String? ?? ''),
                isDeleted: Value(sj['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final sp in changes['serviceParts'] ?? const []) {
        await database.into(database.serviceParts).insertOnConflictUpdate(
              ServicePartsCompanion.insert(
                id: sp['id'] as String,
                serviceId: sp['serviceId'] as String,
                partId: sp['partId'] as String,
                quantity: (sp['quantity'] as num).toInt(),
                priceEach: (sp['priceEach'] as num).toDouble(),
                purchasePriceEach:
                    Value((sp['purchasePriceEach'] as num?)?.toDouble() ?? 0.0),
                updatedAt: Value(sp['updatedAt'] as String? ?? ''),
                isDeleted: Value(sp['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final inv in changes['invoices'] ?? const []) {
        await _upsertInvoiceRemappingUnique(inv);
        applied++;
      }

      for (final sm in changes['stockMovements'] ?? const []) {
        await database.into(database.stockMovements).insertOnConflictUpdate(
              StockMovementsCompanion.insert(
                id: sm['id'] as String,
                partId: sm['partId'] as String,
                quantityChange: (sm['quantityChange'] as num).toInt(),
                balanceAfter: (sm['balanceAfter'] as num).toInt(),
                movementType: sm['movementType'] as String,
                referenceId: Value(sm['referenceId'] as String?),
                notes: Value(sm['notes'] as String?),
                createdDate: sm['createdDate'] as String,
                updatedAt: Value(sm['updatedAt'] as String? ?? ''),
                isDeleted: Value(sm['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final exp in changes['expenses'] ?? const []) {
        await database.into(database.expenses).insertOnConflictUpdate(
              ExpensesCompanion.insert(
                id: exp['id'] as String,
                category: exp['category'] as String,
                isPersonal: Value(exp['isPersonal'] as bool? ?? false),
                amount: (exp['amount'] as num).toDouble(),
                note: Value(exp['note'] as String?),
                entryDate: exp['entryDate'] as String,
                updatedAt: Value(exp['updatedAt'] as String? ?? ''),
                isDeleted: Value(exp['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final emp in changes['employees'] ?? const []) {
        await database.into(database.employees).insertOnConflictUpdate(
              EmployeesCompanion.insert(
                id: emp['id'] as String,
                name: emp['name'] as String,
                monthlySalary: (emp['monthlySalary'] as num).toDouble(),
                updatedAt: Value(emp['updatedAt'] as String? ?? ''),
                isDeleted: Value(emp['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final sal in changes['salaryPayments'] ?? const []) {
        await database.into(database.salaryPayments).insertOnConflictUpdate(
              SalaryPaymentsCompanion.insert(
                id: sal['id'] as String,
                employeeId: sal['employeeId'] as String,
                amount: (sal['amount'] as num).toDouble(),
                paymentDate: sal['paymentDate'] as String,
                status: sal['status'] as String,
                updatedAt: Value(sal['updatedAt'] as String? ?? ''),
                isDeleted: Value(sal['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final att in changes['attendances'] ?? const []) {
        await database.into(database.attendances).insertOnConflictUpdate(
              AttendancesCompanion.insert(
                id: att['id'] as String,
                employeeId: att['employeeId'] as String,
                date: att['date'] as String,
                status: att['status'] as String,
                reportingTime: Value(att['reportingTime'] as String?),
                updatedAt: Value(att['updatedAt'] as String? ?? ''),
                isDeleted: Value(att['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final ctr in changes['counters'] ?? const []) {
        await database.into(database.counters).insertOnConflictUpdate(
              CountersCompanion.insert(
                name: ctr['name'] as String,
                value: Value((ctr['value'] as num?)?.toInt() ?? 0),
                updatedAt: Value(ctr['updatedAt'] as String? ?? ''),
                isDeleted: Value(ctr['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final ss in changes['shopSettings'] ?? const []) {
        await database.into(database.shopSettingsTable).insertOnConflictUpdate(
              ShopSettingsTableCompanion.insert(
                id: ss['id'] as String,
                businessName: ss['businessName'] as String,
                ownerName: Value(ss['ownerName'] as String?),
                phone: ss['phone'] as String,
                address: ss['address'] as String,
                services: ss['services'] as String,
                upiId: Value(ss['upiId'] as String?),
                updatedAt: Value(ss['updatedAt'] as String? ?? ''),
                isDeleted: Value(ss['isDeleted'] as bool? ?? false),
              ),
            );
        applied++;
      }

      for (final acc in changes['personalFinanceAccounts'] ?? const []) {
        await database
            .into(database.personalFinanceAccounts)
            .insertOnConflictUpdate(
              PersonalFinanceAccountsCompanion.insert(
                id: acc['id'] as String,
                name: acc['name'] as String,
                openingBalance: Value(
                  (acc['openingBalance'] as num?)?.toDouble() ?? 0.0,
                ),
                createdDate: acc['createdDate'] as String,
              ),
            );
        applied++;
      }

      for (final tx in changes['personalFinanceTransactions'] ?? const []) {
        await database
            .into(database.personalFinanceTransactions)
            .insertOnConflictUpdate(
              PersonalFinanceTransactionsCompanion.insert(
                id: tx['id'] as String,
                accountId: tx['accountId'] as String,
                type: tx['type'] as String,
                amount: (tx['amount'] as num).toDouble(),
                category: tx['category'] as String,
                payee: Value(tx['payee'] as String?),
                note: Value(tx['note'] as String?),
                transactionDate: tx['transactionDate'] as String,
              ),
            );
        applied++;
      }
    });

    return applied;
  }

  Future<void> _upsertPartRemappingUnique(Map<String, dynamic> p) async {
    final incomingId = p['id'] as String;
    final partNumber = (p['partNumber'] as String).trim().toLowerCase();
    final partName = (p['partName'] as String).trim().toLowerCase();
    final rawCategory = (p['category'] as String?)?.trim().toLowerCase();
    final category =
        (rawCategory == null || rawCategory.isEmpty) ? null : rawCategory;

    final existingByNumber = await (database.select(database.parts)
          ..where((t) => t.partNumber.lower().equals(partNumber)))
        .get();

    final conflicting =
        existingByNumber.where((e) => e.id != incomingId).toList();

    if (conflicting.isNotEmpty) {
      for (final oldRow in conflicting) {
        await (database.update(database.parts)
              ..where((t) => t.id.equals(oldRow.id)))
            .write(
          PartsCompanion(
            partNumber: Value('__remap_${oldRow.id}_$partNumber'),
          ),
        );
      }

      await database.into(database.parts).insertOnConflictUpdate(
            PartsCompanion.insert(
              id: incomingId,
              partNumber: partNumber,
              partName: partName,
              category: Value(category),
              purchasePrice: (p['purchasePrice'] as num).toDouble(),
              sellingPrice: (p['sellingPrice'] as num).toDouble(),
              currentStock: Value((p['currentStock'] as num?)?.toInt() ?? 0),
              lowStockThreshold:
                  Value((p['lowStockThreshold'] as num?)?.toInt() ?? 5),
              updatedAt: Value(p['updatedAt'] as String? ?? ''),
              isDeleted: Value(p['isDeleted'] as bool? ?? false),
            ),
          );

      for (final oldRow in conflicting) {
        final oldId = oldRow.id;
        await (database.update(database.purchases)
              ..where((t) => t.partId.equals(oldId)))
            .write(PurchasesCompanion(partId: Value(incomingId)));
        await (database.update(database.serviceParts)
              ..where((t) => t.partId.equals(oldId)))
            .write(ServicePartsCompanion(partId: Value(incomingId)));
        await (database.update(database.stockMovements)
              ..where((t) => t.partId.equals(oldId)))
            .write(StockMovementsCompanion(partId: Value(incomingId)));

        await (database.delete(database.parts)
              ..where((t) => t.id.equals(oldId)))
            .go();
      }
      return;
    }

    await database.into(database.parts).insertOnConflictUpdate(
          PartsCompanion.insert(
            id: incomingId,
            partNumber: partNumber,
            partName: partName,
            category: Value(category),
            purchasePrice: (p['purchasePrice'] as num).toDouble(),
            sellingPrice: (p['sellingPrice'] as num).toDouble(),
            currentStock: Value((p['currentStock'] as num?)?.toInt() ?? 0),
            lowStockThreshold:
                Value((p['lowStockThreshold'] as num?)?.toInt() ?? 5),
            updatedAt: Value(p['updatedAt'] as String? ?? ''),
            isDeleted: Value(p['isDeleted'] as bool? ?? false),
          ),
        );
  }

  Future<void> _upsertInvoiceRemappingUnique(Map<String, dynamic> inv) async {
    final incomingId = inv['id'] as String;
    final invoiceNumber = (inv['invoiceNumber'] as num).toInt();

    final existingByNumber = await (database.select(database.invoices)
          ..where((t) => t.invoiceNumber.equals(invoiceNumber)))
        .getSingleOrNull();

    if (existingByNumber != null && existingByNumber.id != incomingId) {
      final oldId = existingByNumber.id;
      final tempNumber = -(oldId.hashCode.abs() + 1);
      await (database.update(database.invoices)
            ..where((t) => t.id.equals(oldId)))
          .write(InvoicesCompanion(invoiceNumber: Value(tempNumber)));

      await database.into(database.invoices).insertOnConflictUpdate(
            InvoicesCompanion.insert(
              id: incomingId,
              invoiceNumber: invoiceNumber,
              serviceId: inv['serviceId'] as String,
              totalAmount: (inv['totalAmount'] as num).toDouble(),
              createdDate: inv['createdDate'] as String,
              advanceAmount:
                  Value((inv['advanceAmount'] as num?)?.toDouble() ?? 0.0),
              updatedAt: Value(inv['updatedAt'] as String? ?? ''),
              isDeleted: Value(inv['isDeleted'] as bool? ?? false),
            ),
          );

      await (database.update(database.serviceJobs)
            ..where((t) => t.invoiceId.equals(oldId)))
          .write(ServiceJobsCompanion(invoiceId: Value(incomingId)));

      await (database.delete(database.invoices)
            ..where((t) => t.id.equals(oldId)))
          .go();
      return;
    }

    await database.into(database.invoices).insertOnConflictUpdate(
          InvoicesCompanion.insert(
            id: incomingId,
            invoiceNumber: invoiceNumber,
            serviceId: inv['serviceId'] as String,
            totalAmount: (inv['totalAmount'] as num).toDouble(),
            createdDate: inv['createdDate'] as String,
            advanceAmount:
                Value((inv['advanceAmount'] as num?)?.toDouble() ?? 0.0),
            updatedAt: Value(inv['updatedAt'] as String? ?? ''),
            isDeleted: Value(inv['isDeleted'] as bool? ?? false),
          ),
        );
  }

  @override
  Future<void> clearLocalDataForEpochReset() async {
    await database.transaction(() async {
      await database.delete(database.serviceParts).go();
      await database.delete(database.invoices).go();
      await database.delete(database.serviceJobs).go();
      await database.delete(database.purchases).go();
      await database.delete(database.stockMovements).go();
      await database.delete(database.salaryPayments).go();
      await database.delete(database.attendances).go();
      await database.delete(database.expenses).go();
      await database.delete(database.parts).go();
      await database.delete(database.customers).go();
      await database.delete(database.employees).go();
      await database.delete(database.counters).go();
      await database.delete(database.syncOutbox).go();
      await _setState(_lastPulledSeqKey, '0');
    });
  }

  @override
  Future<String> exportUnsyncedOutboxJson() async {
    final pending = await getPendingMutations(limit: 10000);
    final payload = {
      'app': 'inventory_management_system',
      'exportType': 'stranded_outbox',
      'exportDate': AppDateUtils.nowIso(),
      'count': pending.length,
      'mutations': pending.map((m) => m.toPushJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }
}
