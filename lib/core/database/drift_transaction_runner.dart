import '../../database/app_database.dart';
import 'transaction_runner.dart';

class DriftTransactionRunner implements TransactionRunner {
  final AppDatabase database;

  DriftTransactionRunner(this.database);

  @override
  Future<T> run<T>(Future<T> Function() action) {
    return database.transaction(action);
  }
}
