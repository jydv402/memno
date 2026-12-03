import 'package:meta/meta.dart';

import 'remote_file_metadata.dart';

/// Closed result of downloading the remote sync document.
@immutable
sealed class RemoteDownloadOutcome {
  /// Creates a download outcome.
  const RemoteDownloadOutcome();
}

/// Remote content changed since the cached `ETag` (HTTP 200).
final class RemoteDownloadModified extends RemoteDownloadOutcome {
  /// Raw UTF-8 JSON document string from Drive.
  final String contentJson;

  /// Updated remote metadata including the latest `ETag`.
  final RemoteFileMetadata metadata;

  /// Creates a modified download outcome.
  const RemoteDownloadModified({
    required this.contentJson,
    required this.metadata,
  });
}

/// Remote `ETag` matched `If-None-Match` (HTTP 304); body unchanged.
final class RemoteDownloadNotModified extends RemoteDownloadOutcome {
  /// Current remote metadata.
  final RemoteFileMetadata metadata;

  /// Creates a not-modified download outcome.
  const RemoteDownloadNotModified({required this.metadata});
}

/// Cached `fileId` no longer exists on Drive (HTTP 404).
final class RemoteDownloadNotFound extends RemoteDownloadOutcome {
  /// Creates a not-found download outcome.
  const RemoteDownloadNotFound();
}
