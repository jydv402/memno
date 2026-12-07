import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:googleapis_auth/googleapis_auth.dart' as gapis;
import 'package:http/http.dart' as http;

import '../auth/sync_auth.dart';
import '../models/remote_download_outcome.dart';
import '../models/remote_file_metadata.dart';
import '../models/remote_upload_outcome.dart';
import '../models/sync_failure.dart';
import '../models/sync_result.dart';
import '../remote_store.dart';
import 'drive_constants.dart';

/// Google Drive REST v3 gateway over an authenticated [SyncAuth] client.
///
/// Uses raw HTTP calls rather than generated `googleapis` wrappers so `ETag`,
/// `If-None-Match`, and `If-Match` headers are preserved for optimistic
/// concurrency.
final class DriveRemoteGateway implements RemoteStore {
  final SyncAuth _auth;

  /// Creates a Drive gateway backed by [_auth].
  const DriveRemoteGateway(this._auth);

  @override
  Future<SyncResult<RemoteFileMetadata?>> findSyncFile(String fileName) async {
    final escapedName = fileName.replaceAll("'", r"\'");
    final listUri = Uri.parse(DriveConstants.filesApiBase).replace(
      queryParameters: <String, String>{
        'spaces': DriveConstants.appDataSpace,
        'q': "name = '$escapedName' and trashed = false",
        'fields': 'files(${DriveConstants.fileFields})',
        'pageSize': '1',
      },
    );

    final listResult = await _send((client) => client.get(listUri));
    switch (listResult) {
      case SyncErr(:final failure):
        return SyncErr<RemoteFileMetadata?>(failure);
      case SyncOk(:final value):
        if (value.statusCode < 200 || value.statusCode >= 300) {
          return SyncErr<RemoteFileMetadata?>(_mapHttpFailure(value));
        }
        final fileId = _extractFirstFileId(value.body);
        if (fileId == null) {
          return const SyncOk<RemoteFileMetadata?>(null);
        }
        return fetchFileMetadata(fileId);
    }
  }

  @override
  Future<SyncResult<RemoteFileMetadata?>> fetchFileMetadata(
    String fileId,
  ) async {
    final metaUri = Uri.parse('${DriveConstants.filesApiBase}/$fileId').replace(
      queryParameters: <String, String>{'fields': DriveConstants.fileFields},
    );
    final metaResult = await _send((client) => client.get(metaUri));
    switch (metaResult) {
      case SyncErr(:final failure):
        return SyncErr<RemoteFileMetadata?>(failure);
      case SyncOk(:final value):
        if (value.statusCode == 404) {
          return const SyncOk<RemoteFileMetadata?>(null);
        }
        if (value.statusCode < 200 || value.statusCode >= 300) {
          return SyncErr<RemoteFileMetadata?>(_mapHttpFailure(value));
        }
        final metadata = _parseMetadataResponse(value, fallbackFileId: fileId);
        if (metadata == null) {
          return const SyncErr<RemoteFileMetadata?>(
            SyncStorageFailure('Drive metadata response was malformed.'),
          );
        }
        return SyncOk<RemoteFileMetadata?>(metadata);
    }
  }

  @override
  Future<SyncResult<RemoteFileMetadata>> createSyncFile(
    String fileName,
    String contentJson,
  ) async {
    const boundary = 'memno_sync_multipart_boundary';
    final metadataJson = jsonEncode(<String, Object?>{
      'name': fileName,
      'parents': <String>[DriveConstants.appDataSpace],
    });
    final body =
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadataJson\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$contentJson\r\n'
        '--$boundary--';

    final uri = Uri.parse(DriveConstants.uploadApiBase).replace(
      queryParameters: <String, String>{
        'uploadType': 'multipart',
        'fields': DriveConstants.fileFields,
      },
    );

    final result = await _send(
      (client) => client.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'multipart/related; boundary=$boundary',
        },
        body: utf8.encode(body),
      ),
    );
    switch (result) {
      case SyncErr(:final failure):
        return SyncErr<RemoteFileMetadata>(failure);
      case SyncOk(:final value):
        if (value.statusCode < 200 || value.statusCode >= 300) {
          return SyncErr<RemoteFileMetadata>(_mapHttpFailure(value));
        }
        final metadata = _parseMetadataResponse(value);
        if (metadata == null) {
          return const SyncErr<RemoteFileMetadata>(
            SyncStorageFailure('Drive create response was malformed.'),
          );
        }
        return SyncOk<RemoteFileMetadata>(metadata);
    }
  }

  @override
  Future<SyncResult<RemoteDownloadOutcome>> downloadSyncFile(
    String fileId, {
    String? ifNoneMatchEtag,
  }) async {
    final uri = Uri.parse(
      '${DriveConstants.filesApiBase}/$fileId',
    ).replace(queryParameters: const <String, String>{'alt': 'media'});

    final headers = <String, String>{
      if (ifNoneMatchEtag != null && ifNoneMatchEtag.isNotEmpty)
        'If-None-Match': ifNoneMatchEtag,
    };

    final result = await _send((client) => client.get(uri, headers: headers));
    switch (result) {
      case SyncErr(:final failure):
        return SyncErr<RemoteDownloadOutcome>(failure);
      case SyncOk(:final value):
        if (value.statusCode == 304) {
          final etag = value.headers['etag'] ?? ifNoneMatchEtag ?? '';
          return SyncOk<RemoteDownloadOutcome>(
            RemoteDownloadNotModified(
              metadata: RemoteFileMetadata(fileId: fileId, etag: etag),
            ),
          );
        }
        if (value.statusCode == 404) {
          return const SyncOk<RemoteDownloadOutcome>(RemoteDownloadNotFound());
        }
        if (value.statusCode < 200 || value.statusCode >= 300) {
          return SyncErr<RemoteDownloadOutcome>(_mapHttpFailure(value));
        }
        final etag = value.headers['etag'] ?? '';
        return SyncOk<RemoteDownloadOutcome>(
          RemoteDownloadModified(
            contentJson: utf8.decode(value.bodyBytes),
            metadata: RemoteFileMetadata(fileId: fileId, etag: etag),
          ),
        );
    }
  }

  @override
  Future<SyncResult<RemoteUploadOutcome>> uploadSyncFile(
    String fileId,
    String contentJson, {
    required String ifMatchEtag,
  }) async {
    final uri = Uri.parse('${DriveConstants.uploadApiBase}/$fileId').replace(
      queryParameters: const <String, String>{
        'uploadType': 'media',
        'fields': DriveConstants.fileFields,
      },
    );

    final headers = <String, String>{
      'Content-Type': 'application/json; charset=UTF-8',
      if (ifMatchEtag.isNotEmpty) 'If-Match': ifMatchEtag,
    };

    final result = await _send(
      (client) =>
          client.patch(uri, headers: headers, body: utf8.encode(contentJson)),
    );
    switch (result) {
      case SyncErr(:final failure):
        return SyncErr<RemoteUploadOutcome>(failure);
      case SyncOk(:final value):
        if (value.statusCode == 412) {
          return const SyncOk<RemoteUploadOutcome>(
            RemoteUploadPreconditionFailed(),
          );
        }
        if (value.statusCode < 200 || value.statusCode >= 300) {
          return SyncErr<RemoteUploadOutcome>(_mapHttpFailure(value));
        }
        final metadata = _parseMetadataResponse(value, fallbackFileId: fileId);
        if (metadata == null) {
          return const SyncErr<RemoteUploadOutcome>(
            SyncStorageFailure('Drive upload response was malformed.'),
          );
        }
        return SyncOk<RemoteUploadOutcome>(
          RemoteUploadSucceeded(metadata: metadata),
        );
    }
  }

  Future<SyncResult<http.Response>> _send(
    Future<http.Response> Function(gapis.AuthClient client) request,
  ) async {
    try {
      final client = await _auth.client();
      var response = await request(client);
      if (response.statusCode == 401) {
        await _auth.invalidateClient();
        final refreshedClient = await _auth.client();
        response = await request(refreshedClient);
      }
      return SyncOk<http.Response>(response);
    } on StateError catch (e) {
      return SyncErr<http.Response>(SyncAuthFailure(reason: e.message));
    } on gapis.AccessDeniedException catch (e) {
      return SyncErr<http.Response>(SyncAuthFailure(reason: e.message));
    } on gapis.ServerRequestFailedException catch (e) {
      return SyncErr<http.Response>(SyncAuthFailure(reason: e.message));
    } on SocketException catch (e) {
      return SyncErr<http.Response>(SyncNetworkFailure(e.message));
    } on TimeoutException catch (e) {
      return SyncErr<http.Response>(
        SyncNetworkFailure(e.message ?? 'Request timed out'),
      );
    } on http.ClientException catch (e) {
      return SyncErr<http.Response>(SyncNetworkFailure(e.message));
    }
  }

  SyncFailure _mapHttpFailure(http.Response response) {
    final status = response.statusCode;
    if (status == 429) {
      return SyncRateLimitFailure(
        retryAfterSeconds: _parseRetryAfterSeconds(response, fallback: 60),
      );
    }
    if (status == 403) {
      final rateReason = _extractRateLimitReason(response.body);
      if (rateReason != null) {
        final fallbackSeconds = rateReason == 'dailyLimitExceeded' ? 300 : 60;
        return SyncRateLimitFailure(
          retryAfterSeconds: _parseRetryAfterSeconds(
            response,
            fallback: fallbackSeconds,
          ),
        );
      }
      return const SyncAuthFailure(
        reason: 'HTTP 403 from Drive',
        requiresReauth: false,
      );
    }
    if (status == 401) {
      return const SyncAuthFailure(
        reason: 'HTTP 401 from Drive',
        requiresReauth: true,
      );
    }
    return SyncNetworkFailure('Drive HTTP $status');
  }

  int _parseRetryAfterSeconds(http.Response response, {required int fallback}) {
    final retryHeader = response.headers['retry-after'];
    if (retryHeader == null) return fallback;
    final parsed = int.tryParse(retryHeader);
    return parsed != null && parsed > 0 ? parsed : fallback;
  }

  String? _extractRateLimitReason(String body) {
    const rateReasons = <String>{
      'rateLimitExceeded',
      'userRateLimitExceeded',
      'quotaExceeded',
      'dailyLimitExceeded',
      'sharingRateLimitExceeded',
    };
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<Object?, Object?>) return null;
      final error = decoded['error'];
      if (error is! Map<Object?, Object?>) return null;
      final errors = error['errors'];
      if (errors is! List<Object?>) return null;
      for (final item in errors) {
        if (item is Map<Object?, Object?> && item['reason'] is String) {
          final reason = item['reason'] as String;
          if (rateReasons.contains(reason)) return reason;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String? _extractFirstFileId(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<Object?, Object?>) return null;
      final files = decoded['files'];
      if (files is! List<Object?> || files.isEmpty) return null;
      final first = files.first;
      if (first is Map<Object?, Object?> && first['id'] is String) {
        return first['id'] as String;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  RemoteFileMetadata? _parseMetadataResponse(
    http.Response response, {
    String? fallbackFileId,
  }) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<Object?, Object?>) return null;
      final id = decoded['id'] is String
          ? decoded['id'] as String
          : fallbackFileId;
      if (id == null || id.isEmpty) return null;

      final headerEtag = response.headers['etag'];
      final version = decoded['version'] is String
          ? decoded['version'] as String
          : '';
      final etag = (headerEtag != null && headerEtag.isNotEmpty)
          ? headerEtag
          : (version.isNotEmpty ? 'W/"v$version"' : '');
      final modifiedStr = decoded['modifiedTime'];
      final modifiedAtUtc = modifiedStr is String
          ? DateTime.tryParse(modifiedStr)?.toUtc()
          : null;

      return RemoteFileMetadata(
        fileId: id,
        etag: etag,
        modifiedAtUtc: modifiedAtUtc,
      );
    } catch (_) {
      return null;
    }
  }
}
