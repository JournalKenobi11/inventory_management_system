import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'dart:io';

import '../core/config/establishment_config.dart';

part 'app_database.g.dart';

// ---------- Tables ----------

class Customers extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get mobile => text()();
  TextColumn get vehicleName => text().nullable()();
  TextColumn get createdDate => text()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Parts extends Table {
  TextColumn get id => text()();
  TextColumn get partNumber => text().unique()();
  TextColumn get partName => text()();
  TextColumn get category => text().nullable()();
  RealColumn get purchasePrice => real()();
  RealColumn get sellingPrice => real()();
  IntColumn get currentStock => integer().withDefault(const Constant(0))();
  IntColumn get lowStockThreshold => integer().withDefault(const Constant(5))();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Purchases extends Table {
  TextColumn get id => text()();
  TextColumn get partId => text().references(Parts, #id)();
  IntColumn get quantity => integer()();
  RealColumn get purchasePrice => real()();
  TextColumn get purchaseDate => text()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class ServiceJobs extends Table {
  TextColumn get id => text()();
  TextColumn get customerId => text().references(Customers, #id)();
  TextColumn get problemDesc => text().nullable()();
  RealColumn get labourCharge => real().withDefault(const Constant(0))();
  TextColumn get serviceDate => text()();
  TextColumn get invoiceId => text().nullable()();
  TextColumn get serviceReport => text().nullable()();
  TextColumn get labourEntries => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('completed'))();
  RealColumn get advanceAmount => real().withDefault(const Constant(0.0))();
  TextColumn get advancePaymentMode => text().nullable()();
  TextColumn get advanceNotes => text().nullable()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class ServiceParts extends Table {
  TextColumn get id => text()();
  TextColumn get serviceId => text().references(ServiceJobs, #id)();
  TextColumn get partId => text().references(Parts, #id)();
  IntColumn get quantity => integer()();
  RealColumn get priceEach => real()(); // snapshot selling price at billing time
  RealColumn get purchasePriceEach => real().withDefault(const Constant(0.0))(); // snapshot cost price at billing time
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class StockMovements extends Table {
  TextColumn get id => text()();
  TextColumn get partId => text().references(Parts, #id)();
  IntColumn get quantityChange => integer()(); // +ve for restock/purchase, -ve for billing/sale
  IntColumn get balanceAfter => integer()();
  TextColumn get movementType => text()(); // 'purchase', 'bill', 'adjustment', 'bill_edit_restore'
  TextColumn get referenceId => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get createdDate => text()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Invoices extends Table {
  TextColumn get id => text()();
  IntColumn get invoiceNumber => integer().unique()();
  TextColumn get serviceId => text().references(ServiceJobs, #id)();
  RealColumn get totalAmount => real()();
  TextColumn get createdDate => text()();
  RealColumn get advanceAmount => real().withDefault(const Constant(0.0))();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Expenses extends Table {
  TextColumn get id => text()();
  TextColumn get category => text()();
  BoolColumn get isPersonal => boolean().withDefault(const Constant(false))();
  RealColumn get amount => real()();
  TextColumn get note => text().nullable()();
  TextColumn get entryDate => text()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Employees extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  RealColumn get monthlySalary => real()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class SalaryPayments extends Table {
  TextColumn get id => text()();
  TextColumn get employeeId => text().references(Employees, #id)();
  RealColumn get amount => real()();
  TextColumn get paymentDate => text()();
  TextColumn get status => text()(); // 'paid' | 'pending'
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// Attendance tracking table
class Attendances extends Table {
  TextColumn get id => text()();
  TextColumn get employeeId => text().references(Employees, #id)();
  TextColumn get date => text()(); // YYYY-MM-DD
  TextColumn get status => text()(); // 'present' | 'absent'
  TextColumn get reportingTime => text().nullable()(); // 'HH:mm'
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {employeeId, date},
  ];
}

// Invoice numbering counter — avoids collisions, server-migration-friendly
class Counters extends Table {
  TextColumn get name => text()();
  IntColumn get value => integer().withDefault(const Constant(0))();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {name};
}

// Personal finance accounts table
class PersonalFinanceAccounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  RealColumn get openingBalance => real().withDefault(const Constant(0.0))();
  TextColumn get createdDate => text()();

  @override
  Set<Column> get primaryKey => {id};
}

// Personal finance transactions table
class PersonalFinanceTransactions extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().references(PersonalFinanceAccounts, #id)();
  TextColumn get type => text()(); // 'credit' | 'debit'
  RealColumn get amount => real()();
  TextColumn get category => text()();
  TextColumn get payee => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get transactionDate => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ShopSettingsRow')
class ShopSettingsTable extends Table {
  @override
  String get tableName => 'shop_settings';

  TextColumn get id => text()();
  TextColumn get businessName => text()();
  TextColumn get ownerName => text().nullable()();
  TextColumn get phone => text()();
  TextColumn get address => text()();
  TextColumn get services => text()();
  TextColumn get upiId => text().nullable()();
  TextColumn get updatedAt => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SyncOutboxRow')
class SyncOutbox extends Table {
  @override
  String get tableName => 'sync_outbox';

  TextColumn get id => text()(); // UUID mutation_id (idempotency key)
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()(); // 'upsert' | 'BILL_CREATED' | 'BILL_UPDATED'
  TextColumn get payloadJson => text()();
  TextColumn get createdAt => text()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SyncStateRow')
class SyncState extends Table {
  @override
  String get tableName => 'sync_state';

  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ---------- Database ----------

@DriftDatabase(
  tables: [
    Customers,
    Parts,
    Purchases,
    ServiceJobs,
    ServiceParts,
    StockMovements,
    Invoices,
    Expenses,
    Employees,
    SalaryPayments,
    Attendances,
    Counters,
    PersonalFinanceAccounts,
    PersonalFinanceTransactions,
    ShopSettingsTable,
    SyncOutbox,
    SyncState,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());
  AppDatabase.forShop(String shopId) : super(_openConnection(shopId: shopId));
  AppDatabase.forTesting(super.e) : super();

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      // seed the invoice number counter
      await into(counters).insert(
        CountersCompanion.insert(name: 'invoice_number', value: const Value(0)),
      );
      // seed default owner account
      await into(personalFinanceAccounts).insert(
        PersonalFinanceAccountsCompanion.insert(
          id: 'default-owner-account',
          name: "Owner's Account",
          openingBalance: const Value(0.0),
          createdDate: DateTime.now().toIso8601String(),
        ),
      );
      // seed default shop settings
      await into(shopSettingsTable).insert(
        ShopSettingsTableCompanion.insert(
          id: 'primary_shop',
          businessName: EstablishmentConfig.name,
          ownerName: const Value(''),
          phone: EstablishmentConfig.phone,
          address: EstablishmentConfig.address,
          services: EstablishmentConfig.services,
          upiId: const Value(''),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.createTable(attendances);
      }
      if (from < 3) {
        await m.createTable(personalFinanceAccounts);
        await m.createTable(personalFinanceTransactions);
        await into(personalFinanceAccounts).insert(
          PersonalFinanceAccountsCompanion.insert(
            id: 'default-owner-account',
            name: "Owner's Account",
            openingBalance: const Value(0.0),
            createdDate: DateTime.now().toIso8601String(),
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
      if (from < 4) {
        await m.addColumn(serviceJobs, serviceJobs.serviceReport);
        await m.addColumn(serviceJobs, serviceJobs.labourEntries);
      }
      if (from < 5) {
        await m.addColumn(serviceParts, serviceParts.purchasePriceEach);
        await m.createTable(stockMovements);
      }
      if (from < 6) {
        await m.addColumn(serviceJobs, serviceJobs.status);
        await m.addColumn(serviceJobs, serviceJobs.advanceAmount);
        await m.addColumn(serviceJobs, serviceJobs.advancePaymentMode);
        await m.addColumn(serviceJobs, serviceJobs.advanceNotes);
        await m.addColumn(invoices, invoices.advanceAmount);
      }
      if (from < 7) {
        await m.createTable(shopSettingsTable);
        await into(shopSettingsTable).insert(
          ShopSettingsTableCompanion.insert(
            id: 'primary_shop',
            businessName: EstablishmentConfig.name,
            ownerName: const Value(''),
            phone: EstablishmentConfig.phone,
            address: EstablishmentConfig.address,
            services: EstablishmentConfig.services,
            upiId: const Value(''),
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
      if (from < 8) {
        await m.createTable(syncOutbox);
        await m.createTable(syncState);
        await m.addColumn(customers, customers.updatedAt);
        await m.addColumn(customers, customers.isDeleted);
        await m.addColumn(parts, parts.updatedAt);
        await m.addColumn(parts, parts.isDeleted);
        await m.addColumn(purchases, purchases.updatedAt);
        await m.addColumn(purchases, purchases.isDeleted);
        await m.addColumn(serviceJobs, serviceJobs.updatedAt);
        await m.addColumn(serviceJobs, serviceJobs.isDeleted);
        await m.addColumn(serviceParts, serviceParts.updatedAt);
        await m.addColumn(serviceParts, serviceParts.isDeleted);
        await m.addColumn(stockMovements, stockMovements.updatedAt);
        await m.addColumn(stockMovements, stockMovements.isDeleted);
        await m.addColumn(invoices, invoices.updatedAt);
        await m.addColumn(invoices, invoices.isDeleted);
        await m.addColumn(expenses, expenses.updatedAt);
        await m.addColumn(expenses, expenses.isDeleted);
        await m.addColumn(employees, employees.updatedAt);
        await m.addColumn(employees, employees.isDeleted);
        await m.addColumn(salaryPayments, salaryPayments.updatedAt);
        await m.addColumn(salaryPayments, salaryPayments.isDeleted);
        await m.addColumn(attendances, attendances.updatedAt);
        await m.addColumn(attendances, attendances.isDeleted);
        await m.addColumn(counters, counters.updatedAt);
        await m.addColumn(counters, counters.isDeleted);
        await m.addColumn(shopSettingsTable, shopSettingsTable.updatedAt);
        await m.addColumn(shopSettingsTable, shopSettingsTable.isDeleted);
      }
    },
  );
}

LazyDatabase _openConnection({String? shopId}) {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final fileName = (shopId != null && shopId.isNotEmpty)
        ? 'shop_$shopId.sqlite'
        : 'inventory_management.sqlite';
    final file = File(p.join(dbFolder.path, fileName));
    return NativeDatabase(file);
  });
}
