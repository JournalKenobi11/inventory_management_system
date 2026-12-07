import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../sync/sync.dart';
import '../models/personal_finance_account.dart';
import '../models/personal_finance_monthly_summary.dart';
import '../models/personal_finance_transaction.dart';
import '../repositories/interfaces/personal_finance_account_repository.dart';
import '../repositories/interfaces/personal_finance_transaction_repository.dart';
import '../repositories/sqlite/sqlite_personal_finance_account_repository.dart';
import '../repositories/sqlite/sqlite_personal_finance_transaction_repository.dart';
import '../services/personal_finance_service.dart';

final personalFinanceAccountRepositoryProvider =
    Provider<PersonalFinanceAccountRepository>((ref) {
      return SqlitePersonalFinanceAccountRepository(
        ref.watch(appDatabaseProvider),
      );
    });

final personalFinanceTransactionRepositoryProvider =
    Provider<PersonalFinanceTransactionRepository>((ref) {
      return SqlitePersonalFinanceTransactionRepository(
        ref.watch(appDatabaseProvider),
      );
    });

final personalFinanceServiceProvider = Provider<PersonalFinanceService>((ref) {
  final syncRepo = ref.watch(syncRepositoryProvider);
  final syncService = ref.watch(syncServiceProvider);

  return PersonalFinanceService(
    ref.watch(personalFinanceAccountRepositoryProvider),
    ref.watch(personalFinanceTransactionRepositoryProvider),
    ref.watch(featureGateServiceProvider),
    ({
      required String entityType,
      required String entityId,
      required String operation,
      required Map<String, dynamic> payload,
    }) async {
      await syncRepo.enqueueMutation(
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        payload: payload,
      );
      syncService.scheduleDebouncedSync();
    },
  );
});

final ownerAccountProvider = FutureProvider<PersonalFinanceAccount>((
  ref,
) async {
  final service = ref.watch(personalFinanceServiceProvider);
  return service.getOwnerAccount();
});

final personalFinanceBalanceProvider = FutureProvider<double>((ref) async {
  final service = ref.watch(personalFinanceServiceProvider);
  return service.getCurrentBalance();
});

final personalFinanceMonthlySummaryProvider =
    FutureProvider<PersonalFinanceMonthlySummary>((ref) async {
      final service = ref.watch(personalFinanceServiceProvider);
      return service.getMonthlySummary();
    });

final personalFinanceTransactionsProvider =
    AsyncNotifierProvider<
      PersonalFinanceTransactionsNotifier,
      List<PersonalFinanceTransaction>
    >(PersonalFinanceTransactionsNotifier.new);

class PersonalFinanceTransactionsNotifier
    extends AsyncNotifier<List<PersonalFinanceTransaction>> {
  PersonalFinanceService get service =>
      ref.read(personalFinanceServiceProvider);

  @override
  Future<List<PersonalFinanceTransaction>> build() async {
    return ref.watch(personalFinanceServiceProvider).getTransactions();
  }

  Future<void> loadTransactions() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => service.getTransactions());
  }

  Future<PersonalFinanceTransaction> addTransaction({
    String? accountId,
    required String type,
    required double amount,
    required String category,
    String? payee,
    String? note,
    String? transactionDate,
  }) async {
    final transaction = await service.addTransaction(
      accountId: accountId,
      type: type,
      amount: amount,
      category: category,
      payee: payee,
      note: note,
      transactionDate: transactionDate,
    );

    // Refresh balance, summary, and transaction list
    ref.invalidate(personalFinanceBalanceProvider);
    ref.invalidate(personalFinanceMonthlySummaryProvider);
    ref.invalidate(ownerAccountProvider);

    state = await AsyncValue.guard(() => service.getTransactions());

    return transaction;
  }

  Future<void> updateOpeningBalance({
    String? accountId,
    required double openingBalance,
  }) async {
    await service.updateOpeningBalance(
      accountId: accountId,
      openingBalance: openingBalance,
    );

    ref.invalidate(ownerAccountProvider);
    ref.invalidate(personalFinanceBalanceProvider);
    ref.invalidate(personalFinanceMonthlySummaryProvider);

    state = await AsyncValue.guard(() => service.getTransactions());
  }
}
