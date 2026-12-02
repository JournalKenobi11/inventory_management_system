import '../models/expense.dart';
import '../repositories/interfaces/expense_repository.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/feature_gate/feature_key.dart';
import '../../../core/network/connectivity_service.dart';
import '../../../core/utils/id_generator.dart';
import '../../personal_finance/personal_finance.dart';

class ExpenseService {
  final ExpenseRepository repository;
  final PersonalFinanceService? personalFinanceService;
  final ConnectivityService? connectivityService;
  final FeatureGateService? featureGate;

  ExpenseService(
    this.repository, [
    this.personalFinanceService,
    this.connectivityService,
    this.featureGate,
  ]);

  Future<Expense> createExpense({
    required String category,
    required bool isPersonal,
    required double amount,
    String? note,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
      if (isPersonal) {
        await featureGate!.requireFeature(FeatureKey.personalFinance);
      }
    }
    final trimmedCategory = category.trim();

    if (trimmedCategory.isEmpty) {
      throw ValidationException(
        'Expense category cannot be empty',
      );
    }

    if (amount <= 0) {
      throw ValidationException(
        'Expense amount must be greater than 0',
      );
    }

    if (isPersonal &&
        connectivityService != null &&
        !await connectivityService!.isOnline()) {
      throw NetworkRequiredException(
        'Personal expenses require an active internet connection.',
      );
    }

    final trimmedNote = note?.trim();

    final expense = Expense(
      id: IdGenerator.generate(),
      category: trimmedCategory,
      isPersonal: isPersonal,
      amount: amount,
      note: trimmedNote == null || trimmedNote.isEmpty
          ? null
          : trimmedNote,
      entryDate: DateTime.now().toIso8601String(),
    );

    if (isPersonal && personalFinanceService != null) {
      await personalFinanceService!.addTransaction(
        type: 'debit',
        amount: amount,
        category: trimmedCategory,
        note: trimmedNote,
        payee: 'Personal Expense',
      );
    }

    await repository.create(expense);

    return expense;
  }

  Future<List<Expense>> getAllExpenses() {
    return repository.getAll();
  }

  Future<List<Expense>> getExpensesByDateRange({
    required DateTime start,
    required DateTime end,
  }) {
    if (start.isAfter(end)) {
      throw ValidationException(
        'Start date cannot be after end date',
      );
    }

    return repository.getByDateRange(
      start: start,
      end: end,
    );
  }

  Future<List<Expense>> getExpensesByCategory(
    String category,
  ) {
    final trimmedCategory = category.trim();

    if (trimmedCategory.isEmpty) {
      throw ValidationException(
        'Expense category cannot be empty',
      );
    }

    return repository.getByCategory(trimmedCategory);
  }
}