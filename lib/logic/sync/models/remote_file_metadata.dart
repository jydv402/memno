import 'package:meta/meta.dart';

/// Metadata describing the remote sync file stored in Drive `appDataFolder`.
@immutable
final class RemoteFileMetadata {
  /// Google Drive file identifier.
  final String fileId;

  /// Optimistic concurrency token (`ETag` header or Drive file version token).
  final String etag;

  /// Remote modification timestamp in UTC, when provided by Drive.
  final DateTime? modifiedAtUtc;

  /// Creates remote file metadata.
  const RemoteFileMetadata({
    required this.fileId,
    required this.etag,
    this.modifiedAtUtc,
  });

  @override
  bool operator ==(Object other) =>
      other is RemoteFileMetadata &&
      other.fileId == fileId &&
      other.etag == etag &&
      other.modifiedAtUtc == modifiedAtUtc;

  @override
  int get hashCode => Object.hash(fileId, etag, modifiedAtUtc);
}
