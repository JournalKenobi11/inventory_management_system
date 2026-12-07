import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/feature_gate/feature_key.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/id_generator.dart';
import '../models/personal_finance_account.dart';
import '../models/personal_finance_monthly_summary.dart';
import '../models/personal_finance_transaction.dart';
import '../repositories/interfaces/personal_finance_account_repository.dart';
import '../repositories/interfaces/personal_finance_transaction_repository.dart';

typedef PersonalFinanceMutationEnqueue = Future<void> Function({
  required String entityType,
  required String entityId,
  required String operation,
  required Map<String, dynamic> payload,
});

class PersonalFinanceService {
  final PersonalFinanceAccountRepository accountRepository;
  final PersonalFinanceTransactionRepository transactionRepository;
  final FeatureGateService? featureGate;
  final PersonalFinanceMutationEnqueue? enqueueMutation;

  PersonalFinanceService(
    this.accountRepository,
    this.transactionRepository, [
    this.featureGate,
    this.enqueueMutation,
  ]);

  Future<void> _enqueue(
    String entityType,
    String entityId,
    Map<String, dynamic> payload,
  ) async {
    if (enqueueMutation != null) {
      await enqueueMutation!(
        entityType: entityType,
        entityId: entityId,
        operation: 'upsert',
        payload: payload,
      );
    }
  }

  Future<void> _requirePersonalFinance() async {
    if (featureGate != null) {
      await featureGate!.requireFeature(FeatureKey.personalFinance);
    }
  }

  /// Retrieves the default "Owner's Account". If none exists, creates it.
  Future<PersonalFinanceAccount> getOwnerAccount() async {
    await _requirePersonalFinance();
    final existing = await accountRepository.getDefaultAccount();
    if (existing != null) {
      return existing;
    }

    final defaultAccount = PersonalFinanceAccount(
      id: 'default-owner-account',
      name: "Owner's Account",
      openingBalance: 0.0,
      createdDate: AppDateUtils.nowIso(),
    );

    final created = await accountRepository.create(defaultAccount);
    await _enqueue('personal_finance_account', created.id, created.toJson());
    return created;
  }

  /// Creates a personal finance account.
  Future<PersonalFinanceAccount> createAccount({
    required String name,
    double openingBalance = 0.0,
  }) async {
    await _requirePersonalFinance();
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ValidationException('Account name cannot be empty.');
    }
    if (openingBalance < 0) {
      throw ValidationException('Opening balance cannot be negative.');
    }

    final account = PersonalFinanceAccount(
      id: IdGenerator.generate(),
      name: cleanName,
      openingBalance: openingBalance,
      createdDate: AppDateUtils.nowIso(),
    );

    final created = await accountRepository.create(account);
    await _enqueue('personal_finance_account', created.id, created.toJson());
    return created;
  }

  /// Updates the opening balance for an account.
  Future<void> updateOpeningBalance({
    String? accountId,
    required double openingBalance,
  }) async {
    await _requirePersonalFinance();
    if (openingBalance < 0) {
      throw ValidationException('Opening balance cannot be negative.');
    }

    final account = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (account == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    await accountRepository.updateOpeningBalance(account.id, openingBalance);
    await _enqueue(
      'personal_finance_account',
      account.id,
      account.copyWith(openingBalance: openingBalance).toJson(),
    );
  }

  /// Records a personal credit or debit transaction.
  Future<PersonalFinanceTransaction> addTransaction({
    String? accountId,
    required String type,
    required double amount,
    required String category,
    String? payee,
    String? note,
    String? transactionDate,
  }) async {
    await _requirePersonalFinance();
    final cleanType = type.trim().toLowerCase();
    if (cleanType != 'credit' && cleanType != 'debit') {
      throw ValidationException(
        "Transaction type must be 'credit' or 'debit'.",
      );
    }

    if (amount <= 0) {
      throw ValidationException('Amount must be greater than zero.');
    }

    final cleanCategory = category.trim();
    if (cleanCategory.isEmpty) {
      throw ValidationException('Category cannot be empty.');
    }

    final targetAccount = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (targetAccount == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    final txDate =
        (transactionDate != null && transactionDate.trim().isNotEmpty)
        ? transactionDate.trim()
        : AppDateUtils.nowIso();

    try {
      DateTime.parse(txDate);
    } catch (_) {
      throw ValidationException('Invalid transaction date.');
    }

    final cleanPayee = payee?.trim().isNotEmpty == true ? payee!.trim() : null;
    final cleanNote = note?.trim().isNotEmpty == true ? note!.trim() : null;

    final transaction = PersonalFinanceTransaction(
      id: IdGenerator.generate(),
      accountId: targetAccount.id,
      type: cleanType,
      amount: amount,
      category: cleanCategory,
      payee: cleanPayee,
      note: cleanNote,
      transactionDate: txDate,
    );

    final created = await transactionRepository.create(transaction);
    await _enqueue(
      'personal_finance_transaction',
      created.id,
      created.toJson(),
    );
    return created;
  }

  /// Calculates the current running balance:
  /// balance = openingBalance + totalCredits - totalDebits
  Future<double> getCurrentBalance([String? accountId]) async {
    await _requirePersonalFinance();
    final account = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (account == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    final credits = await transactionRepository.getTotalCredits(
      accountId: account.id,
    );
    final debits = await transactionRepository.getTotalDebits(
      accountId: account.id,
    );

    return account.openingBalance + credits - debits;
  }

  /// Returns transactions for an account ordered newest first.
  Future<List<PersonalFinanceTransaction>> getTransactions([
    String? accountId,
  ]) async {
    await _requirePersonalFinance();
    final account = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (account == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    return transactionRepository.getForAccount(account.id);
  }

  /// Returns transactions filtered by a date range.
  Future<List<PersonalFinanceTransaction>> getTransactionsByDateRange({
    String? accountId,
    required DateTime start,
    required DateTime end,
  }) async {
    await _requirePersonalFinance();
    if (start.isAfter(end)) {
      throw ValidationException('Start date cannot be after end date.');
    }

    final account = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (account == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    return transactionRepository.getByDateRange(
      accountId: account.id,
      start: start,
      end: end,
    );
  }

  /// Calculates the monthly financial summary:
  /// - opening balance
  /// - total credits for the month
  /// - total debits for the month
  /// - net change (credits - debits)
  /// - current balance
  Future<PersonalFinanceMonthlySummary> getMonthlySummary({
    String? accountId,
    DateTime? month,
  }) async {
    await _requirePersonalFinance();
    final account = accountId != null
        ? await accountRepository.getById(accountId)
        : await getOwnerAccount();

    if (account == null) {
      throw NotFoundException('Personal Finance Account', accountId ?? '');
    }

    final targetDate = month ?? DateTime.now();
    final start = DateTime(targetDate.year, targetDate.month, 1);
    final end = DateTime(
      targetDate.year,
      targetDate.month + 1,
      0,
      23,
      59,
      59,
      999,
    );

    final credits = await transactionRepository.getTotalCredits(
      accountId: account.id,
      start: start,
      end: end,
    );

    final debits = await transactionRepository.getTotalDebits(
      accountId: account.id,
      start: start,
      end: end,
    );

    final totalBalance = await getCurrentBalance(account.id);

    return PersonalFinanceMonthlySummary(
      openingBalance: account.openingBalance,
      totalCredits: credits,
      totalDebits: debits,
      netChange: credits - debits,
      currentBalance: totalBalance,
    );
  }
}
