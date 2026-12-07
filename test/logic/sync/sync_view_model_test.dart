import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as gapis;
import 'package:hive/hive.dart';
import 'package:memno/logic/database/code_data.dart';
import 'package:memno/logic/functionality/code_gen.dart';
import 'package:memno/logic/sync/auth/sync_auth.dart';
import 'package:memno/logic/sync/auth/sync_auth_view_model.dart';
import 'package:memno/logic/sync/models/remote_download_outcome.dart';
import 'package:memno/logic/sync/models/remote_file_metadata.dart';
import 'package:memno/logic/sync/models/remote_upload_outcome.dart';
import 'package:memno/logic/sync/models/sync_conflict_backup.dart';
import 'package:memno/logic/sync/models/sync_failure.dart';
import 'package:memno/logic/sync/models/sync_result.dart';
import 'package:memno/logic/sync/models/sync_status.dart';
import 'package:memno/logic/sync/remote_store.dart';
import 'package:memno/logic/sync/sync_merger.dart';
import 'package:memno/logic/sync/sync_state_store.dart';
import 'package:memno/logic/sync/sync_view_model.dart';

final class _InMemorySyncStateStore implements SyncStateStore {
  final Map<String, String> _kv = {};
  Set<int> _dirty = {};
  final Map<String, String> _fileIds = {};
  final Map<String, String> _etags = {};
  final Map<String, int> _lastSynced = {};
  final Map<String, bool> _autoSync = {};
  final Map<String, bool> _liveSync = {};
  final Map<String, List<SyncConflictBackup>> _backups = {};

  @override
  Future<String> deviceId() async => 'device-local-01';

  @override
  Future<String?> value(String key) async => _kv[key];

  @override
  Future<void> setValue(String key, String value) async => _kv[key] = value;

  @override
  Future<Set<int>> dirtyCodes() async => Set<int>.of(_dirty);

  @override
  Future<void> saveDirtyCodes(Set<int> codes) async =>
      _dirty = Set<int>.of(codes);

  @override
  Future<String?> driveFileId(String accountId) async => _fileIds[accountId];

  @override
  Future<void> setDriveFileId(String accountId, String? fileId) async {
    if (fileId == null) {
      _fileIds.remove(accountId);
    } else {
      _fileIds[accountId] = fileId;
    }
  }

  @override
  Future<String?> lastSyncedEtag(String accountId) async => _etags[accountId];

  @override
  Future<void> setLastSyncedEtag(String accountId, String? etag) async {
    if (etag == null) {
      _etags.remove(accountId);
    } else {
      _etags[accountId] = etag;
    }
  }

  @override
  Future<int?> lastSyncedAtMs(String accountId) async => _lastSynced[accountId];

  @override
  Future<void> setLastSyncedAtMs(String accountId, int? epochMs) async {
    if (epochMs == null) {
      _lastSynced.remove(accountId);
    } else {
      _lastSynced[accountId] = epochMs;
    }
  }

  @override
  Future<bool> isAutoSyncEnabled(String accountId) async =>
      _autoSync[accountId] ?? true;

  @override
  Future<void> setAutoSyncEnabled(
    String accountId, {
    required bool isEnabled,
  }) async => _autoSync[accountId] = isEnabled;

  @override
  Future<bool> isLiveSyncEnabled(String accountId) async =>
      _liveSync[accountId] ?? true;

  @override
  Future<void> setLiveSyncEnabled(
    String accountId, {
    required bool isEnabled,
  }) async => _liveSync[accountId] = isEnabled;

  @override
  Future<List<SyncConflictBackup>> conflictBackups(String accountId) async =>
      _backups[accountId] ?? const [];

  @override
  Future<void> saveConflictBackups(
    String accountId,
    List<SyncConflictBackup> backups,
  ) async => _backups[accountId] = List.of(backups);
}

final class _FakeSyncAuth implements SyncAuth {
  bool signedInState = true;
  Account currentAccount = const Account(id: 'u1', email: 'u1@example.com');

  @override
  Future<Account?> account() async => signedInState ? currentAccount : null;

  @override
  Future<gapis.AuthClient> client() async =>
      throw UnimplementedError('Not used with fake RemoteStore');

  @override
  Future<void> invalidateClient() async {}

  @override
  Future<bool> isSignedIn() async => signedInState;

  @override
  Future<void> signIn() async => signedInState = true;

  @override
  Future<void> signOut() async => signedInState = false;
}

final class _FakeRemoteStore implements RemoteStore {
  String? fileId;
  String? contentJson;
  int version = 0;
  int failNextUploadsWith412 = 0;
  int metadataCalls = 0;
  int downloadCalls = 0;
  SyncFailure? forcedError;

  String get currentEtag => '"v$version"';

  @override
  Future<SyncResult<RemoteFileMetadata?>> findSyncFile(String fileName) async {
    if (forcedError != null) return SyncErr(forcedError!);
    if (fileId == null) return const SyncOk(null);
    return SyncOk(RemoteFileMetadata(fileId: fileId!, etag: currentEtag));
  }

  @override
  Future<SyncResult<RemoteFileMetadata?>> fetchFileMetadata(
    String fileId,
  ) async {
    metadataCalls++;
    if (forcedError != null) return SyncErr(forcedError!);
    if (this.fileId != fileId) return const SyncOk(null);
    return SyncOk(RemoteFileMetadata(fileId: fileId, etag: currentEtag));
  }

  @override
  Future<SyncResult<RemoteFileMetadata>> createSyncFile(
    String fileName,
    String contentJson,
  ) async {
    if (forcedError != null) return SyncErr(forcedError!);
    fileId = 'remote-file-1';
    this.contentJson = contentJson;
    version = 1;
    return SyncOk(RemoteFileMetadata(fileId: fileId!, etag: currentEtag));
  }

  @override
  Future<SyncResult<RemoteDownloadOutcome>> downloadSyncFile(
    String fileId, {
    String? ifNoneMatchEtag,
  }) async {
    downloadCalls++;
    if (forcedError != null) return SyncErr(forcedError!);
    if (this.fileId != fileId || contentJson == null) {
      return const SyncOk(RemoteDownloadNotFound());
    }
    if (ifNoneMatchEtag != null && ifNoneMatchEtag == currentEtag) {
      return SyncOk(
        RemoteDownloadNotModified(
          metadata: RemoteFileMetadata(fileId: fileId, etag: currentEtag),
        ),
      );
    }
    return SyncOk(
      RemoteDownloadModified(
        contentJson: contentJson!,
        metadata: RemoteFileMetadata(fileId: fileId, etag: currentEtag),
      ),
    );
  }

  @override
  Future<SyncResult<RemoteUploadOutcome>> uploadSyncFile(
    String fileId,
    String contentJson, {
    required String ifMatchEtag,
  }) async {
    if (forcedError != null) return SyncErr(forcedError!);
    if (failNextUploadsWith412 > 0) {
      failNextUploadsWith412--;
      version++;
      return const SyncOk(RemoteUploadPreconditionFailed());
    }
    if (ifMatchEtag != currentEtag) {
      return const SyncOk(RemoteUploadPreconditionFailed());
    }
    this.contentJson = contentJson;
    version++;
    return SyncOk(
      RemoteUploadSucceeded(
        metadata: RemoteFileMetadata(fileId: fileId, etag: currentEtag),
      ),
    );
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('memno_sync_vm_test_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(CodeDataAdapter());
    }
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'offline edit persists dirty code across restart and pushes on sync',
    () async {
      final store = _InMemorySyncStateStore();
      await store.setAutoSyncEnabled('u1', isEnabled: false);
      final remote = _FakeRemoteStore();

      // First session: create initial remote file, then edit offline.
      var clockMs = 1760000000000;
      DateTime now() =>
          DateTime.fromMillisecondsSinceEpoch(clockMs, isUtc: true);

      final codeGen1 = CodeGen(syncStore: store, now: now, autoInit: false);
      await codeGen1.init();
      final code = await codeGen1.generateCode();
      await codeGen1.addHead(code, 'Initial');
      await codeGen1.addLink(code, 'https://flutter.dev');

      final auth1 = SyncAuthViewModel(_FakeSyncAuth());
      await auth1.load();

      final vm1 = SyncViewModel(
        codeGen: codeGen1,
        authViewModel: auth1,
        remote: remote,
        store: store,
        now: now,
      );
      final firstStatus = await vm1.syncNow(isManual: true);
      expect(firstStatus, isA<SyncSucceeded>());
      expect(codeGen1.dirtyCodes, isEmpty);

      // Edit offline, do NOT sync, close Hive ("app restart").
      clockMs += 5000;
      await codeGen1.addLink(code, 'https://dart.dev');
      expect(codeGen1.dirtyCodes, contains(code));
      vm1.dispose();
      auth1.dispose();
      await Hive.close();

      // Second session: reopen Hive and sync; persisted dirty code must push.
      Hive.init(tempDir.path);
      final codeGen2 = CodeGen(syncStore: store, now: now, autoInit: false);
      await codeGen2.init();
      expect(codeGen2.dirtyCodes, contains(code));

      final auth2 = SyncAuthViewModel(_FakeSyncAuth());
      await auth2.load();
      final vm2 = SyncViewModel(
        codeGen: codeGen2,
        authViewModel: auth2,
        remote: remote,
        store: store,
        now: now,
      );

      final secondStatus = await vm2.syncNow(isManual: true);
      expect(secondStatus, isA<SyncSucceeded>());
      expect((secondStatus as SyncSucceeded).didUpload, isTrue);
      expect(codeGen2.dirtyCodes, isEmpty);

      final parsedRemote = parseSyncDocumentJson(remote.contentJson!);
      expect(parsedRemote?.records[code]?.links, [
        'https://flutter.dev',
        'https://dart.dev',
      ]);

      vm2.dispose();
      auth2.dispose();
    },
  );

  test(
    'retries on 412 CAS conflict and re-creates missing remote file without wiping local',
    () async {
      final store = _InMemorySyncStateStore();
      await store.setAutoSyncEnabled('u1', isEnabled: false);
      final remote = _FakeRemoteStore();
      var clockMs = 1760000100000;
      DateTime now() =>
          DateTime.fromMillisecondsSinceEpoch(clockMs, isUtc: true);

      final codeGen = CodeGen(syncStore: store, now: now, autoInit: false);
      await codeGen.init();
      final code = await codeGen.generateCode();
      await codeGen.addHead(code, 'Survives Remote Delete');

      final auth = SyncAuthViewModel(_FakeSyncAuth());
      await auth.load();
      final vm = SyncViewModel(
        codeGen: codeGen,
        authViewModel: auth,
        remote: remote,
        store: store,
        now: now,
      );

      await vm.syncNow(isManual: true);
      expect(remote.fileId, isNotNull);

      // Simulate remote appDataFolder cleared by user.
      remote.fileId = null;
      remote.contentJson = null;
      clockMs += 1000;
      final recreated = await vm.syncNow(isManual: true);
      expect(recreated, isA<SyncSucceeded>());
      expect(codeGen.codeList, contains(code));
      expect(remote.fileId, isNotNull);

      // Simulate 412 race on next edit.
      clockMs += 1000;
      await codeGen.addLink(code, 'https://pub.dev');
      remote.failNextUploadsWith412 = 1;
      final casResult = await vm.syncNow(isManual: true);
      expect(casResult, isA<SyncSucceeded>());
      expect(codeGen.dirtyCodes, isEmpty);

      vm.dispose();
      auth.dispose();
    },
  );

  test('surfaces SyncAuthFailure on auth rejection without crashing', () async {
    final store = _InMemorySyncStateStore();
    await store.setAutoSyncEnabled('u1', isEnabled: false);
    final remote = _FakeRemoteStore()
      ..forcedError = const SyncAuthFailure(reason: 'revoked');

    final codeGen = CodeGen(syncStore: store, autoInit: false);
    await codeGen.init();
    final auth = SyncAuthViewModel(_FakeSyncAuth());
    await auth.load();

    final vm = SyncViewModel(
      codeGen: codeGen,
      authViewModel: auth,
      remote: remote,
      store: store,
    );

    final result = await vm.syncNow(isManual: true);
    expect(result, isA<SyncFailed>());
    expect((result as SyncFailed).failure, isA<SyncAuthFailure>());

    vm.dispose();
    auth.dispose();
  });

  test(
    'enforces cooldown and emits rate-limit notice on quota errors',
    () async {
      final store = _InMemorySyncStateStore();
      await store.setAutoSyncEnabled('u1', isEnabled: false);
      final remote = _FakeRemoteStore()
        ..forcedError = const SyncRateLimitFailure(retryAfterSeconds: 60);

      var clockMs = 1760000200000;
      DateTime now() =>
          DateTime.fromMillisecondsSinceEpoch(clockMs, isUtc: true);

      final codeGen = CodeGen(syncStore: store, now: now, autoInit: false);
      await codeGen.init();
      final auth = SyncAuthViewModel(_FakeSyncAuth());
      await auth.load();

      final vm = SyncViewModel(
        codeGen: codeGen,
        authViewModel: auth,
        remote: remote,
        store: store,
        now: now,
      );

      final first = await vm.syncNow(isManual: true);
      expect(first, isA<SyncFailed>());
      expect(vm.isRateLimited, isTrue);
      expect(vm.rateLimitNoticeCount, 1);
      expect(
        vm.rateLimitNoticeMessage,
        'Sync is not available at the moment and will be available soon.',
      );

      // During cooldown: auto sync is suppressed without incrementing notice;
      // manual sync still notifies without hitting remote.
      remote.forcedError = null;
      await vm.syncNow(isManual: false);
      expect(vm.rateLimitNoticeCount, 1);
      expect(remote.fileId, isNull);

      await vm.syncNow(isManual: true);
      expect(vm.rateLimitNoticeCount, 2);
      expect(remote.fileId, isNull);

      // Once cooldown expires, sync resumes and clears cooldown.
      clockMs += 61000;
      expect(vm.isRateLimited, isFalse);
      final recovered = await vm.syncNow(isManual: true);
      expect(recovered, isA<SyncSucceeded>());
      expect(remote.fileId, isNotNull);

      vm.dispose();
      auth.dispose();
    },
  );

  test(
    'idle checks use lightweight metadata without downloading media',
    () async {
      final store = _InMemorySyncStateStore();
      await store.setAutoSyncEnabled('u1', isEnabled: false);
      final remote = _FakeRemoteStore();
      var clockMs = 1760000300000;
      DateTime now() =>
          DateTime.fromMillisecondsSinceEpoch(clockMs, isUtc: true);

      final codeGen = CodeGen(syncStore: store, now: now, autoInit: false);
      await codeGen.init();
      final code = await codeGen.generateCode();
      await codeGen.addHead(code, 'Metadata Only Check');

      final auth = SyncAuthViewModel(_FakeSyncAuth());
      await auth.load();
      final vm = SyncViewModel(
        codeGen: codeGen,
        authViewModel: auth,
        remote: remote,
        store: store,
        now: now,
      );

      await vm.syncNow(isManual: true);
      expect(remote.downloadCalls, 0);

      // Idle sync with matching ETag should only call fetchFileMetadata.
      clockMs += 1000;
      final idleStatus = await vm.syncNow(isManual: true);
      expect(idleStatus, isA<SyncSucceeded>());
      expect(remote.metadataCalls, 1);
      expect(remote.downloadCalls, 0);

      // When remote ETag advances, downloadSyncFile runs.
      remote.version++;
      clockMs += 1000;
      final pullStatus = await vm.syncNow(isManual: true);
      expect(pullStatus, isA<SyncSucceeded>());
      expect(remote.metadataCalls, 2);
      expect(remote.downloadCalls, 1);

      vm.dispose();
      auth.dispose();
    },
  );
}
