import 'package:meta/meta.dart';

import 'sync_record.dart';

/// Safety-net snapshot saved locally whenever a locally-dirty record loses a
/// merge (including delete-vs-edit races) so no user edit is silently dropped.
@immutable
final class SyncConflictBackup {
  /// Locally edited record that was overwritten by [remoteWinner].
  final SyncRecord losingLocalRecord;

  /// Winning remote record that replaced [losingLocalRecord].
  final SyncRecord remoteWinner;

  /// UTC timestamp when the conflict backup was captured.
  final DateTime capturedAtUtc;

  /// Creates a conflict backup record.
  const SyncConflictBackup({
    required this.losingLocalRecord,
    required this.remoteWinner,
    required this.capturedAtUtc,
  });

  /// Parses a [SyncConflictBackup] from persisted JSON, returning null if
  /// malformed.
  static SyncConflictBackup? tryFromJson(Map<String, Object?> json) {
    final localRaw = json['local'];
    final remoteRaw = json['remote'];
    final capturedRaw = json['captured_at'];
    if (localRaw is! Map<Object?, Object?> ||
        remoteRaw is! Map<Object?, Object?> ||
        capturedRaw is! String) {
      return null;
    }
    final local = SyncRecord.tryFromJson(_stringMap(localRaw));
    final remote = SyncRecord.tryFromJson(_stringMap(remoteRaw));
    final capturedAt = DateTime.tryParse(capturedRaw)?.toUtc();
    if (local == null || remote == null || capturedAt == null) return null;
    return SyncConflictBackup(
      losingLocalRecord: local,
      remoteWinner: remote,
      capturedAtUtc: capturedAt,
    );
  }

  /// Serializes this backup for storage in `syncBox`.
  Map<String, Object?> toJson() => <String, Object?>{
    'local': losingLocalRecord.toJson(),
    'remote': remoteWinner.toJson(),
    'captured_at': capturedAtUtc.toUtc().toIso8601String(),
  };

  static Map<String, Object?> _stringMap(Map<Object?, Object?> raw) {
    return <String, Object?>{
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
}
