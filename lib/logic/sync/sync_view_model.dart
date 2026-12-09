import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:memno/logic/functionality/code_gen.dart';
import 'package:memno/logic/functionality/debouncer.dart';

import 'auth/sync_auth.dart';
import 'auth/sync_auth_view_model.dart';
import 'drive/drive_constants.dart';
import 'models/remote_download_outcome.dart';
import 'models/remote_file_metadata.dart';
import 'models/remote_upload_outcome.dart';
import 'models/sync_conflict_backup.dart';
import 'models/sync_failure.dart';
import 'models/sync_record.dart';
import 'models/sync_result.dart';
import 'models/sync_status.dart';
import 'remote_store.dart';
import 'sync_merger.dart';
import 'sync_state_store.dart';

/// Orchestrates Google Drive sync triggers, re-entrancy locking, compare-and-swap
/// retries, exponential backoff, and conflict backup management.
final class SyncViewModel extends ChangeNotifier {
  static const int _maxCasAttempts = 3;
  static const int _maxConflictBackups = 20;
  static const Duration _editDebounceDelay = Duration(seconds: 2);
  static const Duration _livePollingInterval = Duration(seconds: 20);
  static const Duration _minPollingInterval = Duration(minutes: 10);
  static const Duration _maxPollingInterval = Duration(minutes: 30);

  final CodeGen _codeGen;
  final SyncAuthViewModel _authViewModel;
  final RemoteStore _remote;
  final SyncStateStore _store;
  final SyncMerger _merger;
  final DateTime Function() _now;
  final Random _random;
  final Debouncer _editDebouncer;

  Timer? _periodicTimer;
  Timer? _retryTimer;
  Future<SyncStatus>? _inFlightSync;
  bool _isResyncQueued = false;
  bool _isForeground = true;
  bool _isDisposed = false;

  String? _boundAccountId;
  bool _isAutoSyncEnabled = true;
  bool _isLiveSyncEnabled = false;
  DateTime? _lastSyncedAtUtc;
  SyncStatus _status = const SyncIdle();
  List<SyncConflictBackup> _conflictBackups = const <SyncConflictBackup>[];
  int _consecutiveFailures = 0;
  Duration _pollingInterval = _minPollingInterval;
  DateTime? _rateLimitedUntilUtc;
  int _rateLimitNoticeCount = 0;
  String? _rateLimitNoticeMessage;

  /// Creates the sync ViewModel and hooks local mutations, auth changes, and
  /// database readiness.
  SyncViewModel({
    required this._codeGen,
    required this._authViewModel,
    required this._remote,
    required this._store,
    this._merger = const SyncMerger(),
    DateTime Function()? now,
    Duration editDebounceDelay = _editDebounceDelay,
    Random? random,
  }) : _now = now ?? DateTime.now,
       _random = random ?? Random(),
       _editDebouncer = Debouncer(editDebounceDelay) {
    _codeGen.addListener(_onDependencyChanged);
    _authViewModel.addListener(_onDependencyChanged);
    _codeGen.onLocalMutation = _onLocalMutation;
    _onDependencyChanged();
  }

  /// Current sealed sync state for UI `Selector` observers.
  SyncStatus get status => _status;

  /// Whether automatic sync (startup, edit debounce, periodic, resume) is on.
  bool get isAutoSyncEnabled => _isAutoSyncEnabled;

  /// Whether live foreground polling (~20s metadata checks) is enabled.
  bool get isLiveSyncEnabled => _isLiveSyncEnabled;

  /// Timestamp of the last completed sync for the signed-in account, if any.
  DateTime? get lastSyncedAtUtc => _lastSyncedAtUtc;

  /// Locally preserved conflict backups awaiting user review or dismissal.
  List<SyncConflictBackup> get conflictBackups => _conflictBackups;

  /// Whether a sync cycle is actively running.
  bool get isSyncing => _status is SyncInProgress;

  /// Monotonic counter incremented when a Drive quota/rate-limit notice should
  /// be surfaced to the user.
  int get rateLimitNoticeCount => _rateLimitNoticeCount;

  /// Latest user-facing notice message associated with [rateLimitNoticeCount].
  String get rateLimitNoticeMessage =>
      _rateLimitNoticeMessage ?? SyncRateLimitFailure.defaultUserMessage;

  /// Whether Drive API cooldown is currently active after a rate-limit error.
  bool get isRateLimited {
    final until = _rateLimitedUntilUtc;
    return until != null && _now().toUtc().isBefore(until);
  }

  /// Runs a sync cycle immediately (manual or automatic), coalescing
  /// overlapping triggers behind the active cycle.
  Future<SyncStatus> syncNow({bool isManual = true}) {
    final active = _inFlightSync;
    if (active != null) {
      if (isManual) _isResyncQueued = true;
      return active;
    }

    final account = _authViewModel.account;
    if (!_codeGen.isReady || !_authViewModel.isSignedIn || account == null) {
      return Future<SyncStatus>.value(_status);
    }
    if (!isManual && !_isAutoSyncEnabled) {
      return Future<SyncStatus>.value(_status);
    }
    if (isRateLimited) {
      if (isManual) {
        _rateLimitNoticeCount++;
        _safeNotify();
      }
      return Future<SyncStatus>.value(_status);
    }

    _retryTimer?.cancel();
    final future = _runSyncCycle(account);
    _inFlightSync = future;
    return future.whenComplete(() {
      _inFlightSync = null;
      if (_isDisposed) return;
      if (_isResyncQueued) {
        _isResyncQueued = false;
        unawaited(syncNow(isManual: false));
      }
    });
  }

  /// Toggles automatic background syncing for the active account.
  Future<void> setAutoSyncEnabled({required bool isEnabled}) async {
    _isAutoSyncEnabled = isEnabled;
    final accountId = _boundAccountId;
    if (accountId != null) {
      await _store.setAutoSyncEnabled(accountId, isEnabled: isEnabled);
    }
    if (!isEnabled) {
      _editDebouncer.cancel();
      _periodicTimer?.cancel();
      _retryTimer?.cancel();
    } else {
      _schedulePeriodicSync();
      unawaited(syncNow(isManual: false));
    }
    _safeNotify();
  }

  /// Toggles live foreground polling (~20s metadata checks) for the active
  /// account.
  Future<void> setLiveSyncEnabled({required bool isEnabled}) async {
    _isLiveSyncEnabled = isEnabled;
    final accountId = _boundAccountId;
    if (accountId != null) {
      await _store.setLiveSyncEnabled(accountId, isEnabled: isEnabled);
    }
    _schedulePeriodicSync();
    if (isEnabled && _isAutoSyncEnabled && _authViewModel.isSignedIn) {
      unawaited(syncNow(isManual: false));
    }
    _safeNotify();
  }

  /// Notifies the orchestrator of app lifecycle transitions so background
  /// polling pauses and mobile resume triggers a fresh pull.
  void onAppLifecycleChanged(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _isForeground = true;
        _pollingInterval = _minPollingInterval;
        _schedulePeriodicSync();
        if (_isAutoSyncEnabled && _authViewModel.isSignedIn) {
          unawaited(syncNow(isManual: false));
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _isForeground = false;
        _periodicTimer?.cancel();
    }
  }

  /// Creates a new note page from [backup]'s losing local content and removes
  /// that backup entry.
  Future<int?> restoreConflictBackup(SyncConflictBackup backup) async {
    if (!_codeGen.isReady) return null;
    final newCode = await _codeGen.generateCode();
    final local = backup.losingLocalRecord;
    final title = local.head == 'Untitled'
        ? 'Untitled (Conflict)'
        : '${local.head} (Conflict)';
    await _codeGen.addHead(newCode, title);
    for (final link in local.links) {
      await _codeGen.addLink(newCode, link);
    }
    if (local.isLiked) {
      await _codeGen.toggleLike(newCode);
    }
    await dismissConflictBackup(backup);
    return newCode;
  }

  /// Removes [backup] from the stored conflict backup list.
  Future<void> dismissConflictBackup(SyncConflictBackup backup) async {
    final accountId = _boundAccountId;
    _conflictBackups = List<SyncConflictBackup>.unmodifiable(
      _conflictBackups.where(
        (b) => !identical(b, backup) && b.capturedAtUtc != backup.capturedAtUtc,
      ),
    );
    if (accountId != null) {
      await _store.saveConflictBackups(accountId, _conflictBackups);
    }
    _safeNotify();
  }

  void _onLocalMutation() {
    if (_isDisposed) return;
    if (!_authViewModel.isSignedIn || !_isAutoSyncEnabled) return;
    if (_inFlightSync != null) {
      _isResyncQueued = true;
      return;
    }
    _editDebouncer(() => unawaited(syncNow(isManual: false)));
  }

  void _onDependencyChanged() {
    if (_isDisposed) return;
    if (!_codeGen.isReady || !_authViewModel.isReady) return;

    final account = _authViewModel.isSignedIn ? _authViewModel.account : null;
    if (account == null) {
      if (_boundAccountId != null || _status is! SyncIdle) {
        _resetForSignedOut();
      }
      return;
    }

    if (_boundAccountId != account.id) {
      _boundAccountId = account.id;
      unawaited(_bindAccountAndSync(account));
    }
  }

  Future<void> _bindAccountAndSync(Account account) async {
    _isAutoSyncEnabled = await _store.isAutoSyncEnabled(account.id);
    _isLiveSyncEnabled = await _store.isLiveSyncEnabled(account.id);
    final lastMs = await _store.lastSyncedAtMs(account.id);
    _lastSyncedAtUtc = lastMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastMs, isUtc: true);
    _conflictBackups = List<SyncConflictBackup>.unmodifiable(
      await _store.conflictBackups(account.id),
    );
    if (_boundAccountId != account.id || _isDisposed) return;

    _status = SyncIdle(lastSyncedAtUtc: _lastSyncedAtUtc);
    _safeNotify();

    if (_isAutoSyncEnabled) {
      _schedulePeriodicSync();
      await syncNow(isManual: false);
    }
  }

  void _resetForSignedOut() {
    _boundAccountId = null;
    _editDebouncer.cancel();
    _periodicTimer?.cancel();
    _retryTimer?.cancel();
    _isResyncQueued = false;
    _consecutiveFailures = 0;
    _rateLimitedUntilUtc = null;
    _lastSyncedAtUtc = null;
    _conflictBackups = const <SyncConflictBackup>[];
    _status = const SyncIdle();
    _safeNotify();
  }

  Future<SyncStatus> _runSyncCycle(Account account) async {
    _setStatus(const SyncInProgress(phase: 'Checking Google Drive'));
    final deviceId = _codeGen.deviceId.isNotEmpty
        ? _codeGen.deviceId
        : await _store.deviceId();
    final isFirstSync = await _store.lastSyncedAtMs(account.id) == null;

    var fileId = await _store.driveFileId(account.id);
    final cachedEtag = await _store.lastSyncedEtag(account.id);

    if (fileId == null) {
      final found = await _remote.findSyncFile(DriveConstants.syncFileName);
      switch (found) {
        case SyncErr(:final failure):
          return _fail(failure);
        case SyncOk(:final value):
          if (value != null) {
            fileId = value.fileId;
            await _store.setDriveFileId(account.id, fileId);
          } else {
            return _createInitialRemoteFile(account, deviceId);
          }
      }
    }

    return _pullMergeAndPush(
      account: account,
      deviceId: deviceId,
      fileId: fileId,
      cachedEtag: cachedEtag,
      isFirstSync: isFirstSync,
    );
  }

  Future<SyncStatus> _createInitialRemoteFile(
    Account account,
    String deviceId,
  ) async {
    _setStatus(const SyncInProgress(phase: 'Uploading notes'));
    final localMap = _snapshotLocalRecords();
    final dirtyCodes = Set<int>.of(_codeGen.dirtyCodes);
    final pushedRevisions = _revisionsFor(localMap, dirtyCodes);
    final nowUtc = _now().toUtc();
    final mergeResult = _merger.merge(
      localRecords: localMap,
      remoteDocument: null,
      dirtyCodes: dirtyCodes,
      deviceId: deviceId,
      nowUtc: nowUtc,
      isFirstSync: true,
    );

    final encoded = await compute(
      encodeSyncDocumentJson,
      mergeResult.mergedDocument,
    );
    final created = await _remote.createSyncFile(
      DriveConstants.syncFileName,
      encoded,
    );
    switch (created) {
      case SyncErr(:final failure):
        return _fail(failure);
      case SyncOk(:final value):
        await _completeCycle(
          accountId: account.id,
          metadata: value,
          pushedRevisions: pushedRevisions,
          prunedTombstones: mergeResult.prunedTombstoneCodes,
          pulledCount: 0,
          didUpload: true,
        );
        return _status;
    }
  }

  Future<SyncStatus> _pullMergeAndPush({
    required Account account,
    required String deviceId,
    required String fileId,
    required String? cachedEtag,
    required bool isFirstSync,
  }) async {
    for (var attempt = 0; attempt < _maxCasAttempts; attempt++) {
      final dirtyCodes = Set<int>.of(_codeGen.dirtyCodes);
      if (attempt == 0 && dirtyCodes.isEmpty && cachedEtag != null) {
        final metaOutcome = await _checkRemoteUnchanged(
          account: account,
          deviceId: deviceId,
          fileId: fileId,
          cachedEtag: cachedEtag,
        );
        if (metaOutcome != null) return metaOutcome;
      }

      final useIfNoneMatch = attempt == 0 && dirtyCodes.isEmpty
          ? cachedEtag
          : null;

      _setStatus(const SyncInProgress(phase: 'Downloading changes'));
      final downloaded = await _remote.downloadSyncFile(
        fileId,
        ifNoneMatchEtag: useIfNoneMatch,
      );

      switch (downloaded) {
        case SyncErr(:final failure):
          return _fail(failure);
        case SyncOk(:final value):
          switch (value) {
            case RemoteDownloadNotFound():
              await _store.setDriveFileId(account.id, null);
              await _store.setLastSyncedEtag(account.id, null);
              return _createInitialRemoteFile(account, deviceId);

            case RemoteDownloadNotModified(:final metadata):
              await _completeCycle(
                accountId: account.id,
                metadata: metadata,
                pushedRevisions: const <int, int>{},
                prunedTombstones: const <int>[],
                pulledCount: 0,
                didUpload: false,
              );
              return _status;

            case RemoteDownloadModified(:final contentJson, :final metadata):
              final outcome = await _applyAndMaybeUpload(
                accountId: account.id,
                deviceId: deviceId,
                remoteMetadata: metadata,
                remoteJson: contentJson,
                dirtyCodes: dirtyCodes,
                isFirstSync: isFirstSync,
              );
              if (outcome != null) return outcome;
          }
      }
    }

    return _fail(
      const SyncConflictRetryExhaustedFailure(attempts: _maxCasAttempts),
    );
  }

  /// Performs a 5-unit metadata check before downloading media when no local
  /// edits are pending; returns a terminal [SyncStatus] if unchanged or missing,
  /// or null when remote changed and full download is needed.
  Future<SyncStatus?> _checkRemoteUnchanged({
    required Account account,
    required String deviceId,
    required String fileId,
    required String cachedEtag,
  }) async {
    final metaResult = await _remote.fetchFileMetadata(fileId);
    switch (metaResult) {
      case SyncErr(:final failure):
        return _fail(failure);
      case SyncOk(:final value):
        if (value == null) {
          await _store.setDriveFileId(account.id, null);
          await _store.setLastSyncedEtag(account.id, null);
          return _createInitialRemoteFile(account, deviceId);
        }
        if (value.etag.isNotEmpty && value.etag == cachedEtag) {
          await _completeCycle(
            accountId: account.id,
            metadata: value,
            pushedRevisions: const <int, int>{},
            prunedTombstones: const <int>[],
            pulledCount: 0,
            didUpload: false,
          );
          return _status;
        }
        return null;
    }
  }

  /// Returns the terminal [SyncStatus] when this attempt finished or failed,
  /// or `null` when a `412 Precondition Failed` should trigger another CAS pass.
  Future<SyncStatus?> _applyAndMaybeUpload({
    required String accountId,
    required String deviceId,
    required RemoteFileMetadata remoteMetadata,
    required String remoteJson,
    required Set<int> dirtyCodes,
    required bool isFirstSync,
  }) async {
    final remoteDoc = await compute(parseSyncDocumentJson, remoteJson);
    if (remoteDoc == null && remoteJson.trim().isNotEmpty) {
      return _fail(
        const SyncStorageFailure('Remote sync file could not be parsed.'),
      );
    }

    _setStatus(const SyncInProgress(phase: 'Merging notes'));
    final localMap = _snapshotLocalRecords();
    final pushedRevisions = _revisionsFor(localMap, dirtyCodes);
    final mergeResult = _merger.merge(
      localRecords: localMap,
      remoteDocument: remoteDoc,
      dirtyCodes: dirtyCodes,
      deviceId: deviceId,
      nowUtc: _now().toUtc(),
      isFirstSync: isFirstSync,
    );

    if (mergeResult.shouldApplyLocally) {
      await _codeGen.applyRemoteRecords([
        for (final record in mergeResult.recordsToApplyLocally)
          record.toCodeData(),
      ]);
    }
    if (mergeResult.conflictBackups.isNotEmpty) {
      await _appendConflictBackups(accountId, mergeResult.conflictBackups);
    }

    if (!mergeResult.shouldUpload) {
      await _completeCycle(
        accountId: accountId,
        metadata: remoteMetadata,
        pushedRevisions: pushedRevisions,
        prunedTombstones: mergeResult.prunedTombstoneCodes,
        pulledCount: mergeResult.recordsToApplyLocally.length,
        didUpload: false,
      );
      return _status;
    }

    _setStatus(const SyncInProgress(phase: 'Uploading changes'));
    final encoded = await compute(
      encodeSyncDocumentJson,
      mergeResult.mergedDocument,
    );
    final uploaded = await _remote.uploadSyncFile(
      remoteMetadata.fileId,
      encoded,
      ifMatchEtag: remoteMetadata.etag,
    );

    switch (uploaded) {
      case SyncErr(:final failure):
        return _fail(failure);
      case SyncOk(:final value):
        switch (value) {
          case RemoteUploadPreconditionFailed():
            return null;
          case RemoteUploadSucceeded(:final metadata):
            await _completeCycle(
              accountId: accountId,
              metadata: metadata,
              pushedRevisions: pushedRevisions,
              prunedTombstones: mergeResult.prunedTombstoneCodes,
              pulledCount: mergeResult.recordsToApplyLocally.length,
              didUpload: true,
            );
            return _status;
        }
    }
  }

  Map<int, SyncRecord> _snapshotLocalRecords() {
    return <int, SyncRecord>{
      for (final data in _codeGen.exportRecords())
        data.code: SyncRecord.fromCodeData(data),
    };
  }

  Map<int, int> _revisionsFor(
    Map<int, SyncRecord> localMap,
    Set<int> dirtyCodes,
  ) {
    return <int, int>{
      for (final code in dirtyCodes)
        if (localMap[code] case final SyncRecord record) code: record.revision,
    };
  }

  Future<void> _appendConflictBackups(
    String accountId,
    List<SyncConflictBackup> added,
  ) async {
    final combined = <SyncConflictBackup>[...added, ..._conflictBackups];
    final capped = combined.length > _maxConflictBackups
        ? combined.sublist(0, _maxConflictBackups)
        : combined;
    _conflictBackups = List<SyncConflictBackup>.unmodifiable(capped);
    await _store.saveConflictBackups(accountId, _conflictBackups);
  }

  Future<void> _completeCycle({
    required String accountId,
    required RemoteFileMetadata metadata,
    required Map<int, int> pushedRevisions,
    required List<int> prunedTombstones,
    required int pulledCount,
    required bool didUpload,
  }) async {
    final syncedAt = _now().toUtc();
    if (pushedRevisions.isNotEmpty) {
      await _codeGen.clearDirtyCodesForRevisions(pushedRevisions);
    }
    if (prunedTombstones.isNotEmpty) {
      await _codeGen.purgeTombstones(prunedTombstones);
    }
    await _store.setDriveFileId(accountId, metadata.fileId);
    if (metadata.etag.isNotEmpty) {
      await _store.setLastSyncedEtag(accountId, metadata.etag);
    }
    await _store.setLastSyncedAtMs(accountId, syncedAt.millisecondsSinceEpoch);

    _lastSyncedAtUtc = syncedAt;
    _consecutiveFailures = 0;
    _rateLimitedUntilUtc = null;
    _pollingInterval = (pulledCount == 0 && !didUpload)
        ? Duration(
            minutes: min(
              _maxPollingInterval.inMinutes,
              _pollingInterval.inMinutes + 5,
            ),
          )
        : _minPollingInterval;
    _schedulePeriodicSync();

    _setStatus(
      SyncSucceeded(
        syncedAtUtc: syncedAt,
        pulledCount: pulledCount,
        didUpload: didUpload,
      ),
    );
  }

  SyncStatus _fail(SyncFailure failure) {
    _consecutiveFailures++;
    var forceNotify = false;
    if (failure is SyncRateLimitFailure) {
      _rateLimitedUntilUtc = _now().toUtc().add(
        Duration(seconds: failure.retryAfterSeconds),
      );
      _rateLimitNoticeMessage = failure.userMessage;
      _rateLimitNoticeCount++;
      forceNotify = true;
    }
    final next = SyncFailed(
      failure: failure,
      lastSyncedAtUtc: _lastSyncedAtUtc,
    );
    final changed = _status != next;
    _status = next;
    if (changed || forceNotify) {
      _safeNotify();
    }
    if (failure is! SyncAuthFailure && failure is! SyncConfigurationFailure) {
      _scheduleRetry(failure);
    }
    return _status;
  }

  void _scheduleRetry(SyncFailure failure) {
    _retryTimer?.cancel();
    if (!_isAutoSyncEnabled || !_authViewModel.isSignedIn || _isDisposed) {
      return;
    }
    final baseSeconds = switch (failure) {
      SyncRateLimitFailure(:final retryAfterSeconds) => retryAfterSeconds,
      _ => min(900, 15 * (1 << min(5, _consecutiveFailures - 1))),
    };
    final jitter = _random.nextInt(max(1, baseSeconds ~/ 4));
    _retryTimer = Timer(
      Duration(seconds: baseSeconds + jitter),
      () => unawaited(syncNow(isManual: false)),
    );
  }

  void _schedulePeriodicSync() {
    _periodicTimer?.cancel();
    if (!_isForeground ||
        !_isAutoSyncEnabled ||
        !_authViewModel.isSignedIn ||
        _isDisposed) {
      return;
    }
    final baseSeconds = _isLiveSyncEnabled
        ? _livePollingInterval.inSeconds
        : _pollingInterval.inSeconds;
    final jitterSeconds = _random.nextInt(max(1, baseSeconds ~/ 6));
    _periodicTimer = Timer(
      Duration(seconds: baseSeconds + jitterSeconds),
      () => unawaited(syncNow(isManual: false)),
    );
  }

  void _setStatus(SyncStatus next) {
    if (_status == next) return;
    _status = next;
    _safeNotify();
  }

  void _safeNotify() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _editDebouncer.cancel();
    _periodicTimer?.cancel();
    _retryTimer?.cancel();
    _codeGen.onLocalMutation = null;
    _codeGen.removeListener(_onDependencyChanged);
    _authViewModel.removeListener(_onDependencyChanged);
    super.dispose();
  }
}
