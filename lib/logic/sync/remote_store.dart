import 'models/remote_download_outcome.dart';
import 'models/remote_file_metadata.dart';
import 'models/remote_upload_outcome.dart';
import 'models/sync_result.dart';

/// Backend-agnostic contract for reading and updating the remote sync file.
abstract interface class RemoteStore {
  /// Finds [fileName] inside the app-private store, returning null if absent.
  Future<SyncResult<RemoteFileMetadata?>> findSyncFile(String fileName);

  /// Fetches lightweight metadata (`ETag`, `modifiedTime`) for [fileId]
  /// without downloading media content; returns null when `404 Not Found`.
  Future<SyncResult<RemoteFileMetadata?>> fetchFileMetadata(String fileId);

  /// Creates [fileName] with initial [contentJson] and returns its metadata.
  Future<SyncResult<RemoteFileMetadata>> createSyncFile(
    String fileName,
    String contentJson,
  );

  /// Downloads [fileId], optionally sending `If-None-Match` with
  /// [ifNoneMatchEtag] to short-circuit unchanged files with `304`.
  Future<SyncResult<RemoteDownloadOutcome>> downloadSyncFile(
    String fileId, {
    String? ifNoneMatchEtag,
  });

  /// Replaces [fileId] with [contentJson] guarded by `If-Match: [ifMatchEtag]`.
  Future<SyncResult<RemoteUploadOutcome>> uploadSyncFile(
    String fileId,
    String contentJson, {
    required String ifMatchEtag,
  });
}
