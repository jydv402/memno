import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as gapis;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:memno/logic/sync/auth/sync_auth.dart';
import 'package:memno/logic/sync/drive/drive_remote_gateway.dart';
import 'package:memno/logic/sync/models/remote_download_outcome.dart';
import 'package:memno/logic/sync/models/remote_upload_outcome.dart';
import 'package:memno/logic/sync/models/sync_failure.dart';
import 'package:memno/logic/sync/models/sync_result.dart';

final class _FakeSyncAuth implements SyncAuth {
  _FakeSyncAuth(this._handler);

  final Future<http.Response> Function(http.Request request) _handler;
  int invalidateCalls = 0;

  @override
  Future<Account?> account() async =>
      const Account(id: 'acct-1', email: 'user@example.com');

  @override
  Future<gapis.AuthClient> client() async {
    return gapis.authenticatedClient(
      MockClient(_handler),
      gapis.AccessCredentials(
        gapis.AccessToken(
          'Bearer',
          'token-$invalidateCalls',
          DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
        null,
        syncScopes,
      ),
    );
  }

  @override
  Future<void> invalidateClient() async {
    invalidateCalls++;
  }

  @override
  Future<bool> isSignedIn() async => true;

  @override
  Future<void> signIn() async {}

  @override
  Future<void> signOut() async {}
}

void main() {
  group('DriveRemoteGateway', () {
    test(
      'findSyncFile queries appDataFolder and fetches ETag metadata',
      () async {
        final seenPaths = <String>[];
        final auth = _FakeSyncAuth((request) async {
          seenPaths.add(
            '${request.method} ${request.url.path}?${request.url.query}',
          );
          if (request.url.queryParameters.containsKey('q')) {
            expect(request.url.queryParameters['spaces'], 'appDataFolder');
            return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'file-123', 'version': '2'},
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'id': 'file-123', 'version': '2'}),
            200,
            headers: {'etag': '"etag-2"'},
          );
        });

        final gateway = DriveRemoteGateway(auth);
        final result = await gateway.findSyncFile('memno.sync.json');

        expect(result, isA<SyncOk<dynamic>>());
        final metadata = (result as SyncOk).value;
        expect(metadata?.fileId, 'file-123');
        expect(metadata?.etag, '"etag-2"');
        expect(seenPaths, hasLength(2));
      },
    );

    test('downloadSyncFile handles 304, 404, and 200 with ETag', () async {
      var mode = 304;
      final auth = _FakeSyncAuth((request) async {
        expect(request.url.queryParameters['alt'], 'media');
        if (mode == 304) {
          expect(request.headers['If-None-Match'], '"etag-1"');
          return http.Response('', 304, headers: {'etag': '"etag-1"'});
        }
        if (mode == 404) {
          return http.Response('not found', 404);
        }
        return http.Response(
          '{"schema_version":2}',
          200,
          headers: {'etag': '"etag-2"'},
        );
      });

      final gateway = DriveRemoteGateway(auth);

      final notModified = await gateway.downloadSyncFile(
        'file-1',
        ifNoneMatchEtag: '"etag-1"',
      );
      expect((notModified as SyncOk).value, isA<RemoteDownloadNotModified>());

      mode = 404;
      final notFound = await gateway.downloadSyncFile('file-1');
      expect((notFound as SyncOk).value, isA<RemoteDownloadNotFound>());

      mode = 200;
      final modified = await gateway.downloadSyncFile('file-1');
      final outcome = (modified as SyncOk).value as RemoteDownloadModified;
      expect(outcome.contentJson, '{"schema_version":2}');
      expect(outcome.metadata.etag, '"etag-2"');
    });

    test(
      'uploadSyncFile sends If-Match and maps 412 to precondition failed',
      () async {
        var status = 412;
        final auth = _FakeSyncAuth((request) async {
          expect(request.method, 'PATCH');
          expect(request.headers['If-Match'], '"etag-1"');
          if (status == 412) return http.Response('', 412);
          return http.Response(
            jsonEncode({'id': 'file-1', 'version': '3'}),
            200,
            headers: {'etag': '"etag-3"'},
          );
        });

        final gateway = DriveRemoteGateway(auth);
        final conflict = await gateway.uploadSyncFile(
          'file-1',
          '{}',
          ifMatchEtag: '"etag-1"',
        );
        expect(
          (conflict as SyncOk).value,
          isA<RemoteUploadPreconditionFailed>(),
        );

        status = 200;
        final ok = await gateway.uploadSyncFile(
          'file-1',
          '{}',
          ifMatchEtag: '"etag-1"',
        );
        final uploaded = (ok as SyncOk).value as RemoteUploadSucceeded;
        expect(uploaded.metadata.etag, '"etag-3"');
      },
    );

    test(
      'retries once after 401 by invalidating client, else returns SyncAuthFailure',
      () async {
        var calls = 0;
        final auth = _FakeSyncAuth((request) async {
          calls++;
          if (calls == 1) return http.Response('unauthorized', 401);
          return http.Response(jsonEncode({'files': []}), 200);
        });

        final gateway = DriveRemoteGateway(auth);
        final recovered = await gateway.findSyncFile('memno.sync.json');
        expect(auth.invalidateCalls, 1);
        expect(recovered, isA<SyncOk<dynamic>>());

        final permanent401Auth = _FakeSyncAuth(
          (_) async => http.Response('unauthorized', 401),
        );
        final failed = await DriveRemoteGateway(
          permanent401Auth,
        ).findSyncFile('memno.sync.json');
        expect(permanent401Auth.invalidateCalls, 1);
        expect((failed as SyncErr).failure, isA<SyncAuthFailure>());
      },
    );

    test(
      'maps 429 to SyncRateLimitFailure and 500 to SyncNetworkFailure',
      () async {
        final rateAuth = _FakeSyncAuth(
          (_) async => http.Response('', 429, headers: {'retry-after': '45'}),
        );
        final rateRes = await DriveRemoteGateway(
          rateAuth,
        ).findSyncFile('memno.sync.json');
        final rateFailure =
            (rateRes as SyncErr).failure as SyncRateLimitFailure;
        expect(rateFailure.retryAfterSeconds, 45);

        final netAuth = _FakeSyncAuth((_) async => http.Response('err', 503));
        final netRes = await DriveRemoteGateway(
          netAuth,
        ).findSyncFile('memno.sync.json');
        expect((netRes as SyncErr).failure, isA<SyncNetworkFailure>());

        final quota403Auth = _FakeSyncAuth(
          (_) async => http.Response(
            jsonEncode({
              'error': {
                'code': 403,
                'errors': [
                  {'reason': 'userRateLimitExceeded'},
                ],
              },
            }),
            403,
          ),
        );
        final quotaRes = await DriveRemoteGateway(
          quota403Auth,
        ).findSyncFile('memno.sync.json');
        expect((quotaRes as SyncErr).failure, isA<SyncRateLimitFailure>());

        final plain403Auth = _FakeSyncAuth(
          (_) async => http.Response('forbidden', 403),
        );
        final plainRes = await DriveRemoteGateway(
          plain403Auth,
        ).findSyncFile('memno.sync.json');
        expect((plainRes as SyncErr).failure, isA<SyncAuthFailure>());
      },
    );
  });
}
