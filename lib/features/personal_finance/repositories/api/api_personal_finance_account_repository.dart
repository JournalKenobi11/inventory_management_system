import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/connectivity_service.dart';
import '../../models/personal_finance_account.dart';
import '../interfaces/personal_finance_account_repository.dart';

class ApiPersonalFinanceAccountRepository
    implements PersonalFinanceAccountRepository {
  final ApiClient apiClient;
  final ConnectivityService connectivityService;

  ApiPersonalFinanceAccountRepository({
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
  Future<PersonalFinanceAccount> create(PersonalFinanceAccount account) async {
    await _ensureOnline();
    final res = await apiClient.post(
      '/personal-finance/accounts',
      body: account.toJson(),
    );
    final data = res['account'] as Map<String, dynamic>? ?? res;
    return PersonalFinanceAccount.fromJson(data);
  }

  @override
  Future<PersonalFinanceAccount?> getById(String id) async {
    await _ensureOnline();
    try {
      final res = await apiClient.get('/personal-finance/accounts/$id');
      final data = res['account'] as Map<String, dynamic>? ?? res;
      return PersonalFinanceAccount.fromJson(data);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<PersonalFinanceAccount?> getDefaultAccount() async {
    await _ensureOnline();
    try {
      final res = await apiClient.get('/personal-finance/accounts/default');
      final raw = res['account'];
      if (raw == null) return null;
      return PersonalFinanceAccount.fromJson(raw as Map<String, dynamic>);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> update(PersonalFinanceAccount account) async {
    await _ensureOnline();
    await apiClient.put(
      '/personal-finance/accounts/${account.id}',
      body: account.toJson(),
    );
  }

  @override
  Future<void> updateOpeningBalance(
    String accountId,
    double openingBalance,
  ) async {
    await _ensureOnline();
    await apiClient.put(
      '/personal-finance/accounts/$accountId/opening-balance',
      body: {'openingBalance': openingBalance},
    );
  }
}
