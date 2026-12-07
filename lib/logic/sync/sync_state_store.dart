import 'models/sync_conflict_backup.dart';

/// Persistence contract for device-local sync metadata, dirty queues, and
/// per-account Drive cursors.
abstract interface class SyncStateStore {
  /// Stable 32-char lowercase hex identifier of this device.
  Future<String> deviceId();

  /// Reads a raw string value by [key], or null when unset.
  Future<String?> value(String key);

  /// Stores a raw string [value] under [key].
  Future<void> setValue(String key, String value);

  /// Persisted note codes with unpushed local edits.
  Future<Set<int>> dirtyCodes();

  /// Replaces the persisted dirty code set with [codes].
  Future<void> saveDirtyCodes(Set<int> codes);

  /// Cached Drive `appDataFolder` file ID for [accountId], or null when unset.
  Future<String?> driveFileId(String accountId);

  /// Stores or clears the cached Drive file ID for [accountId].
  Future<void> setDriveFileId(String accountId, String? fileId);

  /// Cached remote `ETag` from the last completed sync for [accountId].
  Future<String?> lastSyncedEtag(String accountId);

  /// Stores or clears the last synced `ETag` for [accountId].
  Future<void> setLastSyncedEtag(String accountId, String? etag);

  /// UTC epoch milliseconds of the last completed sync for [accountId].
  Future<int?> lastSyncedAtMs(String accountId);

  /// Stores or clears the last synced timestamp for [accountId].
  Future<void> setLastSyncedAtMs(String accountId, int? epochMs);

  /// Whether automatic sync is enabled for [accountId] (defaults to true).
  Future<bool> isAutoSyncEnabled(String accountId);

  /// Persists the automatic-sync preference for [accountId].
  Future<void> setAutoSyncEnabled(String accountId, {required bool isEnabled});

  /// Whether foreground live-sync polling is enabled for [accountId]
  /// (defaults to true).
  Future<bool> isLiveSyncEnabled(String accountId);

  /// Persists the foreground live-sync preference for [accountId].
  Future<void> setLiveSyncEnabled(String accountId, {required bool isEnabled});

  /// Locally preserved conflict backups for [accountId].
  Future<List<SyncConflictBackup>> conflictBackups(String accountId);

  /// Replaces the stored conflict backup list for [accountId].
  Future<void> saveConflictBackups(
    String accountId,
    List<SyncConflictBackup> backups,
  );
}
