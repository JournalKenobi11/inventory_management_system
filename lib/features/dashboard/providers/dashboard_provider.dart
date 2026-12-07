import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';

import '../../billing/repositories/interfaces/invoice_repository.dart';
import '../../billing/repositories/interfaces/service_part_repository.dart';
import '../../billing/repositories/interfaces/service_repository.dart';

import '../../billing/repositories/sqlite/sqlite_invoice_repository.dart';
import '../../billing/repositories/sqlite/sqlite_service_part_repository.dart';
import '../../billing/repositories/sqlite/sqlite_service_repository.dart';

import '../../expenses/repositories/interfaces/expense_repository.dart';
import '../../expenses/repositories/sqlite/sqlite_expense_repository.dart';

import '../../parts/repositories/interfaces/part_repository.dart';
import '../../parts/repositories/sqlite/sqlite_part_repository.dart';

import '../../purchases/purchases.dart';
import '../../salaries/repositories/interfaces/salary_payment_repository.dart';
import '../../salaries/repositories/sqlite/sqlite_salary_payment_repository.dart';

import '../models/dashboard_summary.dart';
import '../services/dashboard_service.dart';

final dashboardInvoiceRepositoryProvider =
    Provider<InvoiceRepository>((ref) {
  return SqliteInvoiceRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardServiceRepositoryProvider =
    Provider<ServiceRepository>((ref) {
  return SqliteServiceRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardServicePartRepositoryProvider =
    Provider<ServicePartRepository>((ref) {
  return SqliteServicePartRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardExpenseRepositoryProvider =
    Provider<ExpenseRepository>((ref) {
  return SqliteExpenseRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardSalaryPaymentRepositoryProvider =
    Provider<SalaryPaymentRepository>((ref) {
  return SqliteSalaryPaymentRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardPartRepositoryProvider =
    Provider<PartRepository>((ref) {
  return SqlitePartRepository(
    ref.watch(appDatabaseProvider),
  );
});

final dashboardServiceProvider =
    Provider<DashboardService>((ref) {
  return DashboardService(
    invoiceRepository:
        ref.watch(dashboardInvoiceRepositoryProvider),
    serviceRepository:
        ref.watch(dashboardServiceRepositoryProvider),
    servicePartRepository:
        ref.watch(
          dashboardServicePartRepositoryProvider,
        ),
    expenseRepository:
        ref.watch(dashboardExpenseRepositoryProvider),
    salaryPaymentRepository:
        ref.watch(
          dashboardSalaryPaymentRepositoryProvider,
        ),
    partRepository:
        ref.watch(dashboardPartRepositoryProvider),
    purchaseService:
        ref.watch(purchaseServiceProvider),
  );
});

final dashboardProvider = FutureProvider.family<
    DashboardSummary,
    DashboardDateRange>(
  (ref, range) {
    return ref
        .watch(dashboardServiceProvider)
        .getSummary(range);
  },
);