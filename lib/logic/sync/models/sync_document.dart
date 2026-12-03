import 'package:meta/meta.dart';

import 'sync_record.dart';

/// Immutable wire-format envelope stored as `memno.sync.json` in Drive.
///
/// Schema version 2 carries per-record LWW metadata and tombstones; [tryFromJson]
/// also accepts schema version 1 backup envelopes by upgrading each note entry.
@immutable
final class SyncDocument {
  /// Wire schema version produced by this client.
  static const int currentSchemaVersion = 2;

  /// Logical document identifier inside `appDataFolder`.
  static const String primaryDocId = 'primary';

  /// Schema version of this payload.
  final int schemaVersion;

  /// Document identifier, normally [primaryDocId].
  final String docId;

  /// Device identifier that wrote this revision.
  final String writerDeviceId;

  /// UTC timestamp when this document was serialized.
  final DateTime writtenAtUtc;

  /// Unmodifiable map of note records keyed by 6-digit note code.
  final Map<int, SyncRecord> records;

  /// Creates an immutable sync document; [records] is wrapped unmodifiably.
  SyncDocument({
    this.schemaVersion = currentSchemaVersion,
    this.docId = primaryDocId,
    required this.writerDeviceId,
    required this.writtenAtUtc,
    required Map<int, SyncRecord> records,
  }) : records = Map<int, SyncRecord>.unmodifiable(records);

  /// Parses a decoded JSON map as a [SyncDocument], returning null if invalid
  /// or from an unsupported newer schema version.
  static SyncDocument? tryFromJson(Map<String, Object?> json) {
    final schemaVersion = json['schema_version'];
    if (schemaVersion is! int ||
        schemaVersion < 1 ||
        schemaVersion > currentSchemaVersion) {
      return null;
    }

    final records = <int, SyncRecord>{};
    if (schemaVersion == 1) {
      final rawNotes = json['notes'];
      if (rawNotes is! List<Object?>) return null;
      for (final item in rawNotes) {
        if (item is! Map<Object?, Object?>) return null;
        final record = SyncRecord.tryFromJson(_stringKeyedMap(item));
        if (record == null) return null;
        records[record.code] = record;
      }
      final exportedAt = json['exported_at'];
      return SyncDocument(
        schemaVersion: 1,
        docId: primaryDocId,
        writerDeviceId: '',
        writtenAtUtc: exportedAt is String
            ? (DateTime.tryParse(exportedAt)?.toUtc() ??
                  DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
            : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        records: records,
      );
    }

    final rawRecords = json['records'];
    final docId = json['doc_id'];
    final deviceId = json['device_id'];
    final writtenAt = json['written_at'];
    if (rawRecords is! Map<Object?, Object?> ||
        docId is! String ||
        deviceId is! String ||
        writtenAt is! String) {
      return null;
    }

    for (final entry in rawRecords.entries) {
      final value = entry.value;
      if (value is! Map<Object?, Object?>) return null;
      final record = SyncRecord.tryFromJson(_stringKeyedMap(value));
      if (record == null) return null;
      records[record.code] = record;
    }

    return SyncDocument(
      schemaVersion: schemaVersion,
      docId: docId,
      writerDeviceId: deviceId,
      writtenAtUtc:
          DateTime.tryParse(writtenAt)?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      records: records,
    );
  }

  /// Encodes this document in the v2 sync JSON wire format.
  Map<String, Object?> toJson() => <String, Object?>{
    'app': 'Memno',
    'schema_version': schemaVersion,
    'doc_id': docId,
    'device_id': writerDeviceId,
    'written_at': writtenAtUtc.toUtc().toIso8601String(),
    'records': <String, Object?>{
      for (final entry in records.entries)
        entry.key.toString(): entry.value.toJson(),
    },
  };

  static Map<String, Object?> _stringKeyedMap(Map<Object?, Object?> raw) {
    return <String, Object?>{
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
}
