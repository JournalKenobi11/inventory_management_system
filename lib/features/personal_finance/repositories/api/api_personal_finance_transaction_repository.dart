import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/connectivity_service.dart';
import '../../models/personal_finance_transaction.dart';
import '../interfaces/personal_finance_transaction_repository.dart';

class ApiPersonalFinanceTransactionRepository
    implements PersonalFinanceTransactionRepository {
  final ApiClient apiClient;
  final ConnectivityService connectivityService;

  ApiPersonalFinanceTransactionRepository({
    required this.apiClient,
    required this.connectivityService,
  });

  Future<void> _ensureOnline() async {
    if (!await connectivityService.isOnline()) {
      throw NetworkRequiredException(
        'Personal Finance requires an active internet connection.',
      );
    }
  }

  @override
  Future<PersonalFinanceTransaction> create(
    PersonalFinanceTransaction transaction,
  ) async {
    await _ensureOnline();
    final res = await apiClient.post(
      '/personal-finance/transactions',
      body: transaction.toJson(),
    );
    final data = res['transaction'] as Map<String, dynamic>? ?? res;
    return PersonalFinanceTransaction.fromJson(data);
  }

  @override
  Future<PersonalFinanceTransaction?> getById(String id) async {
    await _ensureOnline();
    try {
      final res = await apiClient.get('/personal-finance/transactions/$id');
      final data = res['transaction'] as Map<String, dynamic>? ?? res;
      return PersonalFinanceTransaction.fromJson(data);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<List<PersonalFinanceTransaction>> getAll() async {
    await _ensureOnline();
    final res = await apiClient.get('/personal-finance/transactions');
    return _parseList(res['transactions'] ?? res['data']);
  }

  @override
  Future<List<PersonalFinanceTransaction>> getForAccount(
    String accountId,
  ) async {
    await _ensureOnline();
    final res = await apiClient.get(
      '/personal-finance/transactions',
      queryParameters: {'account_id': accountId},
    );
    return _parseList(res['transactions'] ?? res['data']);
  }

  @override
  Future<List<PersonalFinanceTransaction>> getByDateRange({
    required String accountId,
    required DateTime start,
    required DateTime end,
  }) async {
    await _ensureOnline();
    final res = await apiClient.get(
      '/personal-finance/transactions',
      queryParameters: {
        'account_id': accountId,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
      },
    );
    return _parseList(res['transactions'] ?? res['data']);
  }

  @override
  Future<List<PersonalFinanceTransaction>> getByType({
    required String accountId,
    required String type,
  }) async {
    await _ensureOnline();
    final res = await apiClient.get(
      '/personal-finance/transactions',
      queryParameters: {'account_id': accountId, 'type': type},
    );
    return _parseList(res['transactions'] ?? res['data']);
  }

  @override
  Future<List<PersonalFinanceTransaction>> getByCategory({
    required String accountId,
    required String category,
  }) async {
    await _ensureOnline();
    final res = await apiClient.get(
      '/personal-finance/transactions',
      queryParameters: {'account_id': accountId, 'category': category},
    );
    return _parseList(res['transactions'] ?? res['data']);
  }

  @override
  Future<double> getTotalCredits({
    required String accountId,
    DateTime? start,
    DateTime? end,
  }) async {
    final summary = await _getTotals(accountId: accountId, start: start, end: end);
    return (summary['totalCredits'] as num?)?.toDouble() ?? 0.0;
  }

  @override
  Future<double> getTotalDebits({
    required String accountId,
    DateTime? start,
    DateTime? end,
  }) async {
    final summary = await _getTotals(accountId: accountId, start: start, end: end);
    return (summary['totalDebits'] as num?)?.toDouble() ?? 0.0;
  }

  Future<Map<String, dynamic>> _getTotals({
    required String accountId,
    DateTime? start,
    DateTime? end,
  }) async {
    await _ensureOnline();
    return apiClient.get(
      '/personal-finance/summary',
      queryParameters: {
        'account_id': accountId,
        if (start != null) 'start': start.toIso8601String(),
        if (end != null) 'end': end.toIso8601String(),
      },
    );
  }

  @override
  Future<void> delete(String id) async {
    await _ensureOnline();
    await apiClient.delete('/personal-finance/transactions/$id');
  }

  List<PersonalFinanceTransaction> _parseList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (item) => PersonalFinanceTransaction.fromJson(
            Map<String, dynamic>.from(item),
          ),
        )
        .toList();
  }
}
