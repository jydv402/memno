import 'package:meta/meta.dart';

import 'remote_file_metadata.dart';

/// Closed result of an optimistic-concurrency upload (`If-Match`).
@immutable
sealed class RemoteUploadOutcome {
  /// Creates an upload outcome.
  const RemoteUploadOutcome();
}

/// Upload succeeded and updated the remote `ETag`.
final class RemoteUploadSucceeded extends RemoteUploadOutcome {
  /// Updated remote metadata returned by Drive.
  final RemoteFileMetadata metadata;

  /// Creates a succeeded upload outcome.
  const RemoteUploadSucceeded({required this.metadata});
}

/// Remote `ETag` changed before upload (`412 Precondition Failed`).
final class RemoteUploadPreconditionFailed extends RemoteUploadOutcome {
  /// Creates a precondition-failed upload outcome.
  const RemoteUploadPreconditionFailed();
}
