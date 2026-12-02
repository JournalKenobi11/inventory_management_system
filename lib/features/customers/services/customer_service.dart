import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/network/remote_delete_gateway.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/id_generator.dart';
import '../models/customer.dart';
import '../repositories/interfaces/customer_repository.dart';

class CustomerService {
  final CustomerRepository repository;
  final Future<bool> Function(String customerId)? hasBillingHistory;
  final RemoteDeleteGateway? remoteDeleteGateway;
  final FeatureGateService? featureGate;

  CustomerService(
    this.repository, {
    this.hasBillingHistory,
    this.remoteDeleteGateway,
    this.featureGate,
  });

  Future<Customer> createCustomer({
    required String name,
    required String mobile,
    String? vehicleName,
  }) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanName = name.trim();
    final cleanMobile = mobile.trim();
    final cleanVehicle = vehicleName?.trim();

    if (cleanName.isEmpty) {
      throw ValidationException('Customer name cannot be empty');
    }

    if (cleanMobile.isEmpty) {
      throw ValidationException('Customer mobile cannot be empty');
    }

    final customer = Customer(
      id: IdGenerator.generate(),
      name: cleanName,
      mobile: cleanMobile,
      vehicleName: cleanVehicle == null || cleanVehicle.isEmpty
          ? null
          : cleanVehicle,
      createdDate: AppDateUtils.nowIso(),
    );

    return repository.create(customer);
  }

  Future<Customer?> getCustomer(String id) {
    return repository.getById(id);
  }

  Future<List<Customer>> getCustomers() {
    return repository.getAll();
  }

  Future<List<Customer>> searchCustomers(String query) {
    return repository.search(query);
  }

  Future<void> updateCustomer(Customer customer) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    final cleanName = customer.name.trim();
    final cleanMobile = customer.mobile.trim();

    if (cleanName.isEmpty) {
      throw ValidationException('Customer name cannot be empty');
    }

    if (cleanMobile.isEmpty) {
      throw ValidationException('Customer mobile cannot be empty');
    }

    await repository.update(
      customer.copyWith(
        name: cleanName,
        mobile: cleanMobile,
        vehicleName: customer.vehicleName?.trim(),
      ),
    );
  }

  Future<void> deleteCustomer(String id) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    if (hasBillingHistory != null && await hasBillingHistory!(id)) {
      throw ValidationException(
        'Customer cannot be deleted because service/billing history exists.',
      );
    }
    if (remoteDeleteGateway != null) {
      await remoteDeleteGateway!.deleteResource('customers', id);
    }
    return repository.delete(id);
  }
}