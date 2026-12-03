import 'package:meta/meta.dart';

import 'sync_failure.dart';

/// Closed result type for recoverable sync I/O operations.
@immutable
sealed class SyncResult<T> {
  /// Creates a result value.
  const SyncResult();
}

/// Successful sync I/O outcome holding [value].
final class SyncOk<T> extends SyncResult<T> {
  /// Produced value.
  final T value;

  /// Creates a success result.
  const SyncOk(this.value);
}

/// Failed sync I/O outcome holding a typed [failure].
final class SyncErr<T> extends SyncResult<T> {
  /// Typed recoverable failure.
  final SyncFailure failure;

  /// Creates a failure result.
  const SyncErr(this.failure);
}
