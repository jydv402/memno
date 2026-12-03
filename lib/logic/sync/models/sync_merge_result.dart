import 'package:meta/meta.dart';

import 'sync_conflict_backup.dart';
import 'sync_document.dart';
import 'sync_record.dart';

/// Pure output of SyncMerger describing what must change locally and remotely.
@immutable
final class SyncMergeResult {
  /// Resulting merged sync document ready to serialize and upload.
  final SyncDocument mergedDocument;

  /// Records whose local Hive copy must be inserted or updated.
  final List<SyncRecord> recordsToApplyLocally;

  /// Locally-dirty records that lost during merge and were backed up.
  final List<SyncConflictBackup> conflictBackups;

  /// Codes of already-synced tombstones dropped by GC that should be purged
  /// from local storage after upload succeeds.
  final List<int> prunedTombstoneCodes;

  /// Whether the merged document differs from the remote document and should
  /// be uploaded to Drive.
  final bool shouldUpload;

  /// Creates an immutable merge result.
  SyncMergeResult({
    required this.mergedDocument,
    required List<SyncRecord> recordsToApplyLocally,
    required List<SyncConflictBackup> conflictBackups,
    List<int> prunedTombstoneCodes = const <int>[],
    required this.shouldUpload,
  }) : recordsToApplyLocally = List<SyncRecord>.unmodifiable(
         recordsToApplyLocally,
       ),
       conflictBackups = List<SyncConflictBackup>.unmodifiable(conflictBackups),
       prunedTombstoneCodes = List<int>.unmodifiable(prunedTombstoneCodes);

  /// Whether local Hive storage must be updated with remote winners or
  /// reassigned collision codes.
  bool get shouldApplyLocally => recordsToApplyLocally.isNotEmpty;
}
