import 'package:meta/meta.dart';

/// Closed hierarchy of recoverable failures produced by the sync pipeline.
@immutable
sealed class SyncFailure {
  /// Stable machine-readable diagnostic code.
  String get code;

  /// Short human-readable summary safe to display in UI status surfaces.
  String get userMessage;

  /// Creates a failure value.
  const SyncFailure();
}

/// Google OAuth token is missing, revoked, or rejected after refresh.
final class SyncAuthFailure extends SyncFailure {
  /// Underlying reason logged for diagnostics.
  final String reason;

  /// Whether the user must re-authenticate interactively.
  final bool requiresReauth;

  /// Creates an authentication failure.
  const SyncAuthFailure({required this.reason, this.requiresReauth = true});

  @override
  String get code => 'sync_auth_failed';

  @override
  String get userMessage => requiresReauth
      ? 'Google sign-in expired. Please sign in again.'
      : 'Google authorization failed. Please try again.';
}

/// Network or transient server error prevented completing sync.
final class SyncNetworkFailure extends SyncFailure {
  /// Technical detail for diagnostics.
  final String detail;

  /// Creates a network failure.
  const SyncNetworkFailure(this.detail);

  @override
  String get code => 'sync_network_error';

  @override
  String get userMessage => 'Could not reach Google Drive. Check connection.';
}

/// Google Drive API rate limit (`429` or `403` quota/rate reason) occurred.
final class SyncRateLimitFailure extends SyncFailure {
  /// Default user-facing message shown when Drive quota/rate limits trigger.
  static const String defaultUserMessage =
      'Sync is not available at the moment and will be available soon.';

  /// Suggested wait window before retrying, in whole seconds.
  final int retryAfterSeconds;

  /// Creates a rate-limit failure.
  const SyncRateLimitFailure({required this.retryAfterSeconds});

  @override
  String get code => 'sync_rate_limited';

  @override
  String get userMessage => defaultUserMessage;
}

/// Local or remote payload could not be parsed or persisted safely.
final class SyncStorageFailure extends SyncFailure {
  /// Technical detail for diagnostics.
  final String detail;

  /// Creates a storage failure.
  const SyncStorageFailure(this.detail);

  @override
  String get code => 'sync_storage_error';

  @override
  String get userMessage => 'Sync data could not be read or saved.';
}

/// Concurrent uploads hit `412 Precondition Failed` beyond the retry budget.
final class SyncConflictRetryExhaustedFailure extends SyncFailure {
  /// Number of compare-and-swap upload attempts made.
  final int attempts;

  /// Creates a conflict-retry-exhausted failure.
  const SyncConflictRetryExhaustedFailure({required this.attempts});

  @override
  String get code => 'sync_cas_exhausted';

  @override
  String get userMessage =>
      'Another device is actively syncing. Will retry shortly.';
}

/// Sync cannot run because required OAuth or app configuration is missing.
final class SyncConfigurationFailure extends SyncFailure {
  /// Missing configuration detail.
  final String detail;

  /// Creates a configuration failure.
  const SyncConfigurationFailure(this.detail);

  @override
  String get code => 'sync_config_error';

  @override
  String get userMessage => detail;
}
