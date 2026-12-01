/// Storage-agnostic transaction boundary for multi-step Service operations.
abstract class TransactionRunner {
  Future<T> run<T>(Future<T> Function() action);
}

/// Callback for recording an atomic mutation into `sync_outbox` inside a transaction.
typedef OutboxMutationRecorder = Future<void> Function({
  required String entityType,
  required String entityId,
  required String operation,
  required Map<String, dynamic> payload,
});

/// Default pass-through runner for unit tests without a database.
class NoOpTransactionRunner implements TransactionRunner {
  const NoOpTransactionRunner();

  @override
  Future<T> run<T>(Future<T> Function() action) => action();
}
