import 'package:meta/meta.dart';

import 'sync_failure.dart';

/// Closed state machine for sync UI status, making illegal states
/// unrepresentable.
@immutable
sealed class SyncStatus {
  /// Creates a sync status value.
  const SyncStatus();
}

/// No sync is currently running and no error is active.
final class SyncIdle extends SyncStatus {
  /// UTC time of the most recent completed sync, or null if never synced.
  final DateTime? lastSyncedAtUtc;

  /// Creates an idle status.
  const SyncIdle({this.lastSyncedAtUtc});

  @override
  bool operator ==(Object other) =>
      other is SyncIdle && other.lastSyncedAtUtc == lastSyncedAtUtc;

  @override
  int get hashCode => lastSyncedAtUtc.hashCode;
}

/// A sync cycle is currently executing.
final class SyncInProgress extends SyncStatus {
  /// Short label describing the active phase (e.g., `'Checking Drive'`).
  final String phase;

  /// Creates an in-progress status.
  const SyncInProgress({required this.phase});

  @override
  bool operator ==(Object other) =>
      other is SyncInProgress && other.phase == phase;

  @override
  int get hashCode => phase.hashCode;
}

/// Most recent sync cycle succeeded.
final class SyncSucceeded extends SyncStatus {
  /// UTC timestamp when the sync finished.
  final DateTime syncedAtUtc;

  /// Number of remote records applied locally during this cycle.
  final int pulledCount;

  /// Whether local changes were uploaded to Drive during this cycle.
  final bool didUpload;

  /// Creates a succeeded status.
  const SyncSucceeded({
    required this.syncedAtUtc,
    required this.pulledCount,
    required this.didUpload,
  });

  @override
  bool operator ==(Object other) =>
      other is SyncSucceeded &&
      other.syncedAtUtc == syncedAtUtc &&
      other.pulledCount == pulledCount &&
      other.didUpload == didUpload;

  @override
  int get hashCode => Object.hash(syncedAtUtc, pulledCount, didUpload);
}

/// Most recent sync cycle failed with a typed [SyncFailure].
final class SyncFailed extends SyncStatus {
  /// Typed failure describing what went wrong.
  final SyncFailure failure;

  /// UTC timestamp of the last successful sync prior to failure, if any.
  final DateTime? lastSyncedAtUtc;

  /// Creates a failed status.
  const SyncFailed({required this.failure, this.lastSyncedAtUtc});

  @override
  bool operator ==(Object other) =>
      other is SyncFailed &&
      other.failure.code == failure.code &&
      other.failure.userMessage == failure.userMessage &&
      other.lastSyncedAtUtc == lastSyncedAtUtc;

  @override
  int get hashCode =>
      Object.hash(failure.code, failure.userMessage, lastSyncedAtUtc);
}
