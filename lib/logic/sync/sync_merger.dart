import 'dart:convert';

import 'models/sync_conflict_backup.dart';
import 'models/sync_document.dart';
import 'models/sync_merge_result.dart';
import 'models/sync_record.dart';

/// Maximum number of synced tombstones kept in the remote document.
const int maxRetainedTombstones = 500;

/// Retention window for already-synced tombstones before pruning.
const Duration tombstoneRetentionWindow = Duration(days: 90);

/// Top-level isolate entry point that decodes raw sync JSON into a
/// [SyncDocument], returning null if the payload is malformed or unsupported.
SyncDocument? parseSyncDocumentJson(String rawJson) {
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) return null;
    final stringMap = <String, Object?>{
      for (final entry in decoded.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
    return SyncDocument.tryFromJson(stringMap);
  } catch (_) {
    return null;
  }
}

/// Top-level isolate entry point that serializes a [SyncDocument] to JSON.
String encodeSyncDocumentJson(SyncDocument document) =>
    jsonEncode(document.toJson());

/// Pure, deterministic LWW merge calculator with zero Flutter, Hive, or I/O
/// dependencies.
final class SyncMerger {
  /// Creates a merge calculator.
  const SyncMerger();

  /// Merges [localRecords] with [remoteDocument] using per-record
  /// last-write-wins ordering (`updatedAtMs`, tie-broken by `updatedByDevice`,
  /// `revision`, and tombstone precedence).
  ///
  /// When a locally dirty record loses to a remote record, a
  /// [SyncConflictBackup] is emitted so no user edit is silently lost. On
  /// first sync, disjoint newly created live notes sharing the same 6-digit
  /// code across distinct devices are both kept by reassigning an unused code
  /// to the losing note.
  SyncMergeResult merge({
    required Map<int, SyncRecord> localRecords,
    SyncDocument? remoteDocument,
    required Set<int> dirtyCodes,
    required String deviceId,
    required DateTime nowUtc,
    required bool isFirstSync,
  }) {
    final remoteRecords = remoteDocument?.records ?? const <int, SyncRecord>{};
    final allCodes = <int>{...localRecords.keys, ...remoteRecords.keys};
    final usedCodes = Set<int>.of(allCodes);

    final merged = <int, SyncRecord>{};
    final toApplyLocally = <SyncRecord>[];
    final conflictBackups = <SyncConflictBackup>[];

    for (final code in allCodes) {
      _mergeCode(
        code: code,
        local: localRecords[code],
        remote: remoteRecords[code],
        dirtyCodes: dirtyCodes,
        deviceId: deviceId,
        nowUtc: nowUtc,
        isFirstSync: isFirstSync,
        usedCodes: usedCodes,
        merged: merged,
        toApplyLocally: toApplyLocally,
        conflictBackups: conflictBackups,
      );
    }

    final prunedCodes = <int>[];
    final pruned = pruneTombstones(
      merged,
      dirtyCodes: dirtyCodes,
      nowUtc: nowUtc,
      prunedCodesOut: prunedCodes,
    );

    final mergedDocument = SyncDocument(
      writerDeviceId: deviceId,
      writtenAtUtc: nowUtc.toUtc(),
      records: pruned,
    );

    return SyncMergeResult(
      mergedDocument: mergedDocument,
      recordsToApplyLocally: toApplyLocally,
      conflictBackups: conflictBackups,
      prunedTombstoneCodes: prunedCodes,
      shouldUpload: _differsFromRemote(pruned, remoteDocument),
    );
  }

  /// Drops already-synced tombstones beyond [maxTombstones] or older than
  /// [retentionWindow], keeping live records and dirty tombstones intact.
  Map<int, SyncRecord> pruneTombstones(
    Map<int, SyncRecord> records, {
    required Set<int> dirtyCodes,
    required DateTime nowUtc,
    int maxTombstones = maxRetainedTombstones,
    Duration retentionWindow = tombstoneRetentionWindow,
    List<int>? prunedCodesOut,
  }) {
    final cutoffMs = nowUtc
        .toUtc()
        .subtract(retentionWindow)
        .millisecondsSinceEpoch;
    final cleanTombstones = <SyncRecord>[];
    final result = <int, SyncRecord>{};

    for (final entry in records.entries) {
      final record = entry.value;
      if (!record.isDeleted || dirtyCodes.contains(record.code)) {
        result[entry.key] = record;
      } else {
        cleanTombstones.add(record);
      }
    }

    cleanTombstones.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    for (var i = 0; i < cleanTombstones.length; i++) {
      final tombstone = cleanTombstones[i];
      if (i < maxTombstones && tombstone.updatedAtMs >= cutoffMs) {
        result[tombstone.code] = tombstone;
      } else {
        prunedCodesOut?.add(tombstone.code);
      }
    }
    return result;
  }

  void _mergeCode({
    required int code,
    required SyncRecord? local,
    required SyncRecord? remote,
    required Set<int> dirtyCodes,
    required String deviceId,
    required DateTime nowUtc,
    required bool isFirstSync,
    required Set<int> usedCodes,
    required Map<int, SyncRecord> merged,
    required List<SyncRecord> toApplyLocally,
    required List<SyncConflictBackup> conflictBackups,
  }) {
    if (local == null && remote != null) {
      merged[code] = remote;
      toApplyLocally.add(remote);
      return;
    }
    if (remote == null && local != null) {
      merged[code] = local;
      return;
    }
    if (local == null || remote == null) return;
    if (local == remote) {
      merged[code] = local;
      return;
    }

    if (_isIndependentCodeCollision(local, remote, isFirstSync: isFirstSync)) {
      final winner = _pickWinner(local, remote);
      final loser = identical(winner, local) ? remote : local;
      final newCode = _allocateUnusedCode(usedCodes, code);
      final reassigned = loser.copyWith(
        code: newCode,
        updatedAtMs: nowUtc.toUtc().millisecondsSinceEpoch,
        updatedByDevice: deviceId,
        revision: loser.revision + 1,
      );
      merged[code] = winner;
      merged[newCode] = reassigned;
      if (identical(winner, remote)) {
        toApplyLocally.add(remote);
      }
      toApplyLocally.add(reassigned);
      return;
    }

    final winner = _pickWinner(local, remote);
    merged[code] = winner;
    if (identical(winner, remote)) {
      toApplyLocally.add(remote);
      if (dirtyCodes.contains(code)) {
        conflictBackups.add(
          SyncConflictBackup(
            losingLocalRecord: local,
            remoteWinner: remote,
            capturedAtUtc: nowUtc.toUtc(),
          ),
        );
      }
    }
  }

  SyncRecord _pickWinner(SyncRecord local, SyncRecord remote) {
    if (remote.updatedAtMs != local.updatedAtMs) {
      return remote.updatedAtMs > local.updatedAtMs ? remote : local;
    }
    final deviceOrder = remote.updatedByDevice.compareTo(local.updatedByDevice);
    if (deviceOrder != 0) {
      return deviceOrder > 0 ? remote : local;
    }
    if (remote.revision != local.revision) {
      return remote.revision > local.revision ? remote : local;
    }
    if (remote.isDeleted != local.isDeleted) {
      return remote.isDeleted ? remote : local;
    }
    return remote;
  }

  bool _isIndependentCodeCollision(
    SyncRecord local,
    SyncRecord remote, {
    required bool isFirstSync,
  }) {
    if (!isFirstSync || local.isDeleted || remote.isDeleted) return false;
    if (local.revision > 1 || remote.revision > 1) return false;
    if (local.updatedByDevice.isEmpty ||
        remote.updatedByDevice.isEmpty ||
        local.updatedByDevice == remote.updatedByDevice) {
      return false;
    }
    final localLinks = local.links.toSet();
    final sharesLink = remote.links.any(localLinks.contains);
    return local.head != remote.head && !sharesLink;
  }

  int _allocateUnusedCode(Set<int> usedCodes, int seedCode) {
    var candidate = seedCode;
    for (var offset = 1; offset <= 900000; offset++) {
      candidate = 100000 + ((seedCode - 100000 + offset) % 900000);
      if (usedCodes.add(candidate)) return candidate;
    }
    return candidate;
  }

  bool _differsFromRemote(
    Map<int, SyncRecord> merged,
    SyncDocument? remoteDocument,
  ) {
    if (remoteDocument == null ||
        remoteDocument.schemaVersion != SyncDocument.currentSchemaVersion) {
      return true;
    }
    final remoteRecords = remoteDocument.records;
    if (merged.length != remoteRecords.length) return true;
    for (final entry in merged.entries) {
      if (remoteRecords[entry.key] != entry.value) return true;
    }
    return false;
  }
}
