import 'dart:convert';
import 'dart:math';

import 'package:hive_flutter/hive_flutter.dart';

import 'models/sync_conflict_backup.dart';
import 'sync_state_store.dart';

/// Hive-backed persistence for sync-only state that stays local to the device.
///
/// Stores the device ID, legacy migration flag, dirty-code queue, and
/// account-namespaced Drive cursors and conflict backups in `syncBox` as plain
/// strings, avoiding generated Hive adapters.
final class SyncStore implements SyncStateStore {
  /// Hive box holding sync state as string key/value pairs.
  static const String boxName = 'syncBox';

  /// Key of the device ID entry inside [boxName].
  static const String deviceIdKey = 'device_id';

  static const String _dirtyCodesKey = 'dirty_codes';

  Box<String>? _box;

  @override
  Future<String> deviceId() async {
    final box = await _ensureBox();
    final existing = box.get(deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;

    final id = _generateId();
    await box.put(deviceIdKey, id);
    return id;
  }

  @override
  Future<String?> value(String key) async {
    final box = await _ensureBox();
    return box.get(key);
  }

  @override
  Future<void> setValue(String key, String value) async {
    final box = await _ensureBox();
    await box.put(key, value);
  }

  @override
  Future<Set<int>> dirtyCodes() async {
    final raw = await value(_dirtyCodesKey);
    if (raw == null || raw.isEmpty) return <int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return <int>{};
      return <int>{
        for (final item in decoded)
          if (item is int) item,
      };
    } catch (_) {
      return <int>{};
    }
  }

  @override
  Future<void> saveDirtyCodes(Set<int> codes) async {
    final sorted = codes.toList()..sort();
    await setValue(_dirtyCodesKey, jsonEncode(sorted));
  }

  @override
  Future<String?> driveFileId(String accountId) =>
      value(_accountKey(accountId, 'drive_file_id'));

  @override
  Future<void> setDriveFileId(String accountId, String? fileId) =>
      _setOrDelete(_accountKey(accountId, 'drive_file_id'), fileId);

  @override
  Future<String?> lastSyncedEtag(String accountId) =>
      value(_accountKey(accountId, 'last_synced_etag'));

  @override
  Future<void> setLastSyncedEtag(String accountId, String? etag) =>
      _setOrDelete(_accountKey(accountId, 'last_synced_etag'), etag);

  @override
  Future<int?> lastSyncedAtMs(String accountId) async {
    final raw = await value(_accountKey(accountId, 'last_synced_at_ms'));
    return raw == null ? null : int.tryParse(raw);
  }

  @override
  Future<void> setLastSyncedAtMs(String accountId, int? epochMs) =>
      _setOrDelete(
        _accountKey(accountId, 'last_synced_at_ms'),
        epochMs?.toString(),
      );

  @override
  Future<bool> isAutoSyncEnabled(String accountId) async {
    final raw = await value(_accountKey(accountId, 'auto_sync_enabled'));
    return raw == null ? true : raw == '1';
  }

  @override
  Future<void> setAutoSyncEnabled(
    String accountId, {
    required bool isEnabled,
  }) => setValue(
    _accountKey(accountId, 'auto_sync_enabled'),
    isEnabled ? '1' : '0',
  );

  @override
  Future<bool> isLiveSyncEnabled(String accountId) async {
    final raw = await value(_accountKey(accountId, 'live_sync_enabled'));
    return raw == null ? true : raw == '1';
  }

  @override
  Future<void> setLiveSyncEnabled(
    String accountId, {
    required bool isEnabled,
  }) => setValue(
    _accountKey(accountId, 'live_sync_enabled'),
    isEnabled ? '1' : '0',
  );

  @override
  Future<List<SyncConflictBackup>> conflictBackups(String accountId) async {
    final raw = await value(_accountKey(accountId, 'conflict_backups'));
    if (raw == null || raw.isEmpty) return const <SyncConflictBackup>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return const <SyncConflictBackup>[];
      final backups = <SyncConflictBackup>[];
      for (final item in decoded) {
        if (item is! Map<Object?, Object?>) continue;
        final map = <String, Object?>{
          for (final entry in item.entries)
            if (entry.key is String) entry.key as String: entry.value,
        };
        final parsed = SyncConflictBackup.tryFromJson(map);
        if (parsed != null) backups.add(parsed);
      }
      return backups;
    } catch (_) {
      return const <SyncConflictBackup>[];
    }
  }

  @override
  Future<void> saveConflictBackups(
    String accountId,
    List<SyncConflictBackup> backups,
  ) {
    final key = _accountKey(accountId, 'conflict_backups');
    if (backups.isEmpty) return _setOrDelete(key, null);
    final encoded = jsonEncode([for (final b in backups) b.toJson()]);
    return setValue(key, encoded);
  }

  Future<void> _setOrDelete(String key, String? value) async {
    final box = await _ensureBox();
    if (value == null || value.isEmpty) {
      await box.delete(key);
    } else {
      await box.put(key, value);
    }
  }

  String _accountKey(String accountId, String suffix) =>
      'acct.$accountId.$suffix';

  Future<Box<String>> _ensureBox() async {
    final existing = _box;
    if (existing != null && existing.isOpen) return existing;
    final opened = Hive.isBoxOpen(boxName)
        ? Hive.box<String>(boxName)
        : await Hive.openBox<String>(boxName);
    _box = opened;
    return opened;
  }

  String _generateId() {
    final rnd = Random.secure();
    return List<String>.generate(
      16,
      (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
