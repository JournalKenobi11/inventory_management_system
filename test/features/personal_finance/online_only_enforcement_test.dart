import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/network/api_client.dart';
import 'package:inventory_management_system/core/network/connectivity_service.dart';
import 'package:inventory_management_system/core/network/remote_delete_gateway.dart';
import 'package:inventory_management_system/features/customers/customers.dart';
import 'package:inventory_management_system/features/customers/repositories/interfaces/customer_repository.dart';
import 'package:inventory_management_system/features/expenses/expenses.dart';
import 'package:inventory_management_system/features/personal_finance/repositories/api/api_personal_finance_account_repository.dart';
import 'package:inventory_management_system/features/personal_finance/repositories/api/api_personal_finance_transaction_repository.dart';

class _FakeExpenseRepo implements ExpenseRepository {
  final List<Expense> items = [];

  @override
  Future<void> create(Expense expense) async => items.add(expense);

  @override
  Future<List<Expense>> getAll() async => items;

  @override
  Future<List<Expense>> getByCategory(String category) async =>
      items.where((e) => e.category == category).toList();

  @override
  Future<List<Expense>> getByDateRange({
    required DateTime start,
    required DateTime end,
  }) async =>
      items;
}

class _FakeCustomerRepo implements CustomerRepository {
  final List<Customer> items = [];

  @override
  Future<Customer> create(Customer customer) async {
    items.add(customer);
    return customer;
  }

  @override
  Future<void> delete(String id) async {
    items.removeWhere((c) => c.id == id);
  }

  @override
  Future<List<Customer>> getAll() async => items;

  @override
  Future<Customer?> getById(String id) async =>
      items.where((c) => c.id == id).firstOrNull;

  @override
  Future<List<Customer>> search(String query) async => items;

  @override
  Future<void> update(Customer customer) async {}
}

void main() {
  test('Personal Finance API repositories block offline access', () async {
    final connectivity = StaticConnectivityService(online: false);
    final apiClient = ApiClient(
      getAccessToken: () async => 'token',
      getDeviceId: () async => 'dev-1',
      getDeviceSecret: () async => 'secret',
    );
    final accountRepo = ApiPersonalFinanceAccountRepository(
      apiClient: apiClient,
      connectivityService: connectivity,
    );
    final txRepo = ApiPersonalFinanceTransactionRepository(
      apiClient: apiClient,
      connectivityService: connectivity,
    );

    await expectLater(
      () => accountRepo.getDefaultAccount(),
      throwsA(isA<NetworkRequiredException>()),
    );
    await expectLater(
      () => txRepo.getAll(),
      throwsA(isA<NetworkRequiredException>()),
    );
  });

  test('ExpenseService fails loudly for personal expense when offline', () async {
    final connectivity = StaticConnectivityService(online: false);
    final expenseRepo = _FakeExpenseRepo();
    final expenseService = ExpenseService(
      expenseRepo,
      null,
      connectivity,
    );

    await expectLater(
      () => expenseService.createExpense(
        category: 'Fuel',
        isPersonal: true,
        amount: 500,
      ),
      throwsA(isA<NetworkRequiredException>()),
    );
    expect(expenseRepo.items, isEmpty);

    // Business expenses still work offline
    final biz = await expenseService.createExpense(
      category: 'Rent',
      isPersonal: false,
      amount: 1000,
    );
    expect(biz.isPersonal, isFalse);
    expect(expenseRepo.items.length, 1);
  });

  test('CustomerService.deleteCustomer requires internet via RemoteDeleteGateway', () async {
    final connectivity = StaticConnectivityService(online: false);
    final apiClient = ApiClient(
      getAccessToken: () async => 'token',
      getDeviceId: () async => 'dev-1',
      getDeviceSecret: () async => 'secret',
    );
    final deleteGateway = ApiRemoteDeleteGateway(
      apiClient: apiClient,
      connectivityService: connectivity,
    );
    final customerRepo = _FakeCustomerRepo();
    final customerService = CustomerService(
      customerRepo,
      remoteDeleteGateway: deleteGateway,
    );

    final created = await customerService.createCustomer(
      name: 'Ramesh',
      mobile: '9876543210',
    );

    await expectLater(
      () => customerService.deleteCustomer(created.id),
      throwsA(isA<NetworkRequiredException>()),
    );
    expect(customerRepo.items.length, 1);
  });
}
