import 'package:meta/meta.dart';

import 'package:memno/logic/database/code_data.dart';

/// Immutable representation of a single note record exchanged by sync.
///
/// Decouples pure-Dart merge logic from Hive's mutable [CodeData] subclass.
@immutable
final class SyncRecord {
  /// Six-digit note page identifier in the range 100000 to 999999.
  final int code;

  /// Note title, defaulting to `'Untitled'` when unset.
  final String head;

  /// Unmodifiable list of entry strings in insertion order.
  final List<String> links;

  /// Whether the note is favorited.
  final bool isLiked;

  /// Legacy local-time `DateTime.toString()` string preserved for display.
  final String date;

  /// Last-edit timestamp in UTC epoch milliseconds (LWW ordering key).
  final int updatedAtMs;

  /// Identifier of the device that wrote the last edit (LWW tie-breaker).
  final String updatedByDevice;

  /// Per-record revision counter bumped on each local mutation.
  final int revision;

  /// Whether this record is a delete tombstone rather than a live note.
  final bool isDeleted;

  /// Creates an immutable sync record; [links] is wrapped unmodifiably.
  SyncRecord({
    required this.code,
    required this.head,
    required List<String> links,
    required this.isLiked,
    required this.date,
    required this.updatedAtMs,
    required this.updatedByDevice,
    required this.revision,
    required this.isDeleted,
  }) : links = List<String>.unmodifiable(links);

  /// Builds a [SyncRecord] snapshot from a Hive [CodeData] row.
  factory SyncRecord.fromCodeData(CodeData data) {
    return SyncRecord(
      code: data.code,
      head: data.head,
      links: data.links,
      isLiked: data.liked,
      date: data.date,
      updatedAtMs: data.updatedAtMs,
      updatedByDevice: data.updatedByDevice,
      revision: data.revision,
      isDeleted: data.isDeleted,
    );
  }

  /// Parses a [SyncRecord] from a decoded JSON map, returning null when
  /// required fields are missing or malformed.
  static SyncRecord? tryFromJson(Map<String, Object?> json) {
    final code = json['code'];
    final head = json['head'];
    final rawLinks = json['links'];
    final liked = json['liked'];
    final date = json['date'];
    if (code is! int ||
        head is! String ||
        rawLinks is! List<Object?> ||
        liked is! bool ||
        date is! String) {
      return null;
    }

    final links = <String>[];
    for (final entry in rawLinks) {
      if (entry is! String) return null;
      links.add(entry);
    }

    final updatedAt = json['updatedAt'];
    final updatedBy = json['updatedBy'];
    final rev = json['rev'];
    final deleted = json['deleted'];

    return SyncRecord(
      code: code,
      head: head,
      links: links,
      isLiked: liked,
      date: date,
      updatedAtMs: updatedAt is int
          ? updatedAt
          : (DateTime.tryParse(date)?.toUtc().millisecondsSinceEpoch ?? 0),
      updatedByDevice: updatedBy is String ? updatedBy : '',
      revision: rev is int ? rev : 0,
      isDeleted: deleted is bool ? deleted : false,
    );
  }

  /// Converts this snapshot back into a Hive [CodeData] row for persistence.
  CodeData toCodeData() {
    return CodeData(
      code,
      List<String>.of(links),
      date,
      isLiked,
      head,
      updatedAt: updatedAtMs,
      updatedBy: updatedByDevice,
      rev: revision,
      deleted: isDeleted,
    );
  }

  /// Encodes this record for the v2 sync JSON wire format.
  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'head': head,
    'links': links,
    'liked': isLiked,
    'date': date,
    'updatedAt': updatedAtMs,
    'updatedBy': updatedByDevice,
    'rev': revision,
    'deleted': isDeleted,
  };

  /// Returns a copy with the given fields replaced.
  SyncRecord copyWith({
    int? code,
    String? head,
    List<String>? links,
    bool? isLiked,
    String? date,
    int? updatedAtMs,
    String? updatedByDevice,
    int? revision,
    bool? isDeleted,
  }) {
    return SyncRecord(
      code: code ?? this.code,
      head: head ?? this.head,
      links: links ?? this.links,
      isLiked: isLiked ?? this.isLiked,
      date: date ?? this.date,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      updatedByDevice: updatedByDevice ?? this.updatedByDevice,
      revision: revision ?? this.revision,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SyncRecord) return false;
    if (other.code != code ||
        other.head != head ||
        other.isLiked != isLiked ||
        other.date != date ||
        other.updatedAtMs != updatedAtMs ||
        other.updatedByDevice != updatedByDevice ||
        other.revision != revision ||
        other.isDeleted != isDeleted ||
        other.links.length != links.length) {
      return false;
    }
    for (var i = 0; i < links.length; i++) {
      if (other.links[i] != links[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    code,
    head,
    Object.hashAll(links),
    isLiked,
    date,
    updatedAtMs,
    updatedByDevice,
    revision,
    isDeleted,
  );
}
