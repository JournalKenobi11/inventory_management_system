import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../models/attendance.dart';
import '../models/attendance_config.dart';
import '../models/attendance_period.dart';
import '../models/employee.dart';
import '../models/employee_attendance_summary.dart';
import '../models/salary_payment.dart';
import '../repositories/interfaces/attendance_repository.dart';
import '../repositories/interfaces/employee_repository.dart';
import '../repositories/interfaces/salary_payment_repository.dart';
import '../repositories/sqlite/sqlite_attendance_repository.dart';
import '../repositories/sqlite/sqlite_employee_repository.dart';
import '../repositories/sqlite/sqlite_salary_payment_repository.dart';
import '../services/attendance_service.dart';
import '../services/salary_service.dart';

final employeeRepositoryProvider =
    Provider<EmployeeRepository>((ref) {
  return SqliteEmployeeRepository(
    ref.watch(appDatabaseProvider),
  );
});

final salaryPaymentRepositoryProvider =
    Provider<SalaryPaymentRepository>((ref) {
  return SqliteSalaryPaymentRepository(
    ref.watch(appDatabaseProvider),
  );
});

final attendanceRepositoryProvider =
    Provider<AttendanceRepository>((ref) {
  return SqliteAttendanceRepository(
    ref.watch(appDatabaseProvider),
  );
});

final attendanceConfigProvider =
    Provider<AttendanceConfig>((ref) {
  return const AttendanceConfig();
});

final salaryServiceProvider = Provider<SalaryService>((ref) {
  return SalaryService(
    ref.watch(employeeRepositoryProvider),
    ref.watch(salaryPaymentRepositoryProvider),
    ref.watch(attendanceRepositoryProvider),
    ref.watch(remoteDeleteGatewayProvider),
    ref.watch(featureGateServiceProvider),
  );
});

final attendanceServiceProvider = Provider<AttendanceService>((ref) {
  return AttendanceService(
    ref.watch(employeeRepositoryProvider),
    ref.watch(attendanceRepositoryProvider),
    config: ref.watch(attendanceConfigProvider),
    remoteDeleteGateway: ref.watch(remoteDeleteGatewayProvider),
    featureGate: ref.watch(featureGateServiceProvider),
  );
});

final selectedAttendancePeriodProvider =
    NotifierProvider<AttendancePeriodNotifier, AttendancePeriod>(
  AttendancePeriodNotifier.new,
);

class AttendancePeriodNotifier extends Notifier<AttendancePeriod> {
  @override
  AttendancePeriod build() => AttendancePeriod.thisMonth;

  void setPeriod(AttendancePeriod period) {
    state = period;
  }
}

final todayAttendanceMapProvider =
    FutureProvider<Map<String, Attendance>>((ref) async {
  final service = ref.watch(attendanceServiceProvider);
  return service.getTodayAttendanceForAll();
});

final employeeAttendanceSummariesProvider =
    FutureProvider<Map<String, EmployeeAttendanceSummary>>((ref) async {
  final service = ref.watch(attendanceServiceProvider);
  final period = ref.watch(selectedAttendancePeriodProvider);
  final range = period.getDateRange();
  return service.getSummariesForPeriod(
    startDate: range.startDate,
    endDate: range.endDate,
  );
});

final employeesProvider =
    AsyncNotifierProvider<EmployeesNotifier, List<Employee>>(
  EmployeesNotifier.new,
);

class EmployeesNotifier
    extends AsyncNotifier<List<Employee>> {
  SalaryService get service => ref.read(salaryServiceProvider);

  @override
  Future<List<Employee>> build() {
    return ref.watch(salaryServiceProvider).getEmployees();
  }

  Future<void> loadEmployees() async {
    state = const AsyncLoading();

    state = await AsyncValue.guard(
      () => service.getEmployees(),
    );
  }

  Future<void> addEmployee({
    required String name,
    required double monthlySalary,
  }) async {
    state = await AsyncValue.guard(() async {
      await service.createEmployee(
        name: name,
        monthlySalary: monthlySalary,
      );

      return service.getEmployees();
    });
  }

  Future<void> updateEmployee(Employee employee) async {
    state = await AsyncValue.guard(() async {
      await service.updateEmployee(employee);

      return service.getEmployees();
    });
  }

  Future<void> deleteEmployee(String id) async {
    state = await AsyncValue.guard(() async {
      await service.deleteEmployee(id);

      return service.getEmployees();
    });
  }
}

final salaryPaymentsProvider =
    AsyncNotifierProvider<
        SalaryPaymentsNotifier,
        List<SalaryPayment>>(
  SalaryPaymentsNotifier.new,
);

class SalaryPaymentsNotifier
    extends AsyncNotifier<List<SalaryPayment>> {
  SalaryService get service => ref.read(salaryServiceProvider);

  @override
  Future<List<SalaryPayment>> build() {
    return ref.watch(salaryServiceProvider).getSalaryPayments();
  }

  Future<void> loadPayments() async {
    state = const AsyncLoading();

    state = await AsyncValue.guard(
      () => service.getSalaryPayments(),
    );
  }

  Future<void> recordPayment({
    required String employeeId,
    required double amount,
    SalaryPaymentStatus status = SalaryPaymentStatus.paid,
  }) async {
    state = await AsyncValue.guard(() async {
      await service.recordPayment(
        employeeId: employeeId,
        amount: amount,
        status: status,
      );

      return service.getSalaryPayments();
    });
  }

  Future<void> markStatus({
    required String paymentId,
    required SalaryPaymentStatus status,
  }) async {
    state = await AsyncValue.guard(() async {
      await service.markPaymentStatus(
        paymentId: paymentId,
        status: status,
      );

      return service.getSalaryPayments();
    });
  }

  Future<void> loadForEmployee(String employeeId) async {
    state = await AsyncValue.guard(
      () => service.getPaymentsForEmployee(employeeId),
    );
  }

  Future<void> loadByDateRange({
    required DateTime start,
    required DateTime end,
  }) async {
    state = await AsyncValue.guard(
      () => service.getPaymentsByDateRange(
        start: start,
        end: end,
      ),
    );
  }
}