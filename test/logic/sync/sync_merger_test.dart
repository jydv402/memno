import 'package:flutter_test/flutter_test.dart';
import 'package:memno/logic/sync/models/sync_document.dart';
import 'package:memno/logic/sync/models/sync_record.dart';
import 'package:memno/logic/sync/sync_merger.dart';

SyncRecord _record({
  required int code,
  String head = 'Note',
  List<String> links = const ['https://example.com'],
  bool isLiked = false,
  String date = '2026-11-16 10:00:00.000',
  required int updatedAtMs,
  String updatedByDevice = 'dev-a',
  int revision = 1,
  bool isDeleted = false,
}) {
  return SyncRecord(
    code: code,
    head: head,
    links: links,
    isLiked: isLiked,
    date: date,
    updatedAtMs: updatedAtMs,
    updatedByDevice: updatedByDevice,
    revision: revision,
    isDeleted: isDeleted,
  );
}

void main() {
  const merger = SyncMerger();
  final nowUtc = DateTime.utc(2026, 12, 1, 12, 0, 0);

  group('SyncMerger', () {
    test('picks newer updatedAtMs in both directions', () {
      final local = <int, SyncRecord>{
        100001: _record(code: 100001, head: 'Local Newer', updatedAtMs: 2000),
        100002: _record(code: 100002, head: 'Local Older', updatedAtMs: 1000),
      };
      final remote = SyncDocument(
        writerDeviceId: 'dev-b',
        writtenAtUtc: nowUtc,
        records: {
          100001: _record(
            code: 100001,
            head: 'Remote Older',
            updatedAtMs: 1000,
            updatedByDevice: 'dev-b',
          ),
          100002: _record(
            code: 100002,
            head: 'Remote Newer',
            updatedAtMs: 3000,
            updatedByDevice: 'dev-b',
          ),
          100003: _record(
            code: 100003,
            head: 'Remote Only',
            updatedAtMs: 1500,
            updatedByDevice: 'dev-b',
          ),
        },
      );

      final result = merger.merge(
        localRecords: local,
        remoteDocument: remote,
        dirtyCodes: const {100001},
        deviceId: 'dev-a',
        nowUtc: nowUtc,
        isFirstSync: false,
      );

      expect(result.mergedDocument.records[100001]?.head, 'Local Newer');
      expect(result.mergedDocument.records[100002]?.head, 'Remote Newer');
      expect(result.mergedDocument.records[100003]?.head, 'Remote Only');
      expect(
        result.recordsToApplyLocally.map((r) => r.code),
        unorderedEquals([100002, 100003]),
      );
      expect(result.shouldUpload, isTrue);
      expect(result.conflictBackups, isEmpty);
    });

    test(
      'breaks equal timestamps deterministically by deviceId then tombstone',
      () {
        final tieMs = nowUtc.millisecondsSinceEpoch;
        final local = {
          100001: _record(
            code: 100001,
            head: 'From A',
            updatedAtMs: tieMs,
            updatedByDevice: 'dev-a',
          ),
        };
        final remote = SyncDocument(
          writerDeviceId: 'dev-b',
          writtenAtUtc: nowUtc,
          records: {
            100001: _record(
              code: 100001,
              head: 'From B',
              updatedAtMs: tieMs,
              updatedByDevice: 'dev-b',
            ),
          },
        );

        final res = merger.merge(
          localRecords: local,
          remoteDocument: remote,
          dirtyCodes: const {},
          deviceId: 'dev-a',
          nowUtc: nowUtc,
          isFirstSync: false,
        );
        expect(res.mergedDocument.records[100001]?.head, 'From B');

        final sameDeviceRemote = SyncDocument(
          writerDeviceId: 'dev-a',
          writtenAtUtc: nowUtc,
          records: {
            100001: _record(
              code: 100001,
              head: 'From A',
              updatedAtMs: tieMs,
              updatedByDevice: 'dev-a',
              isDeleted: true,
            ),
          },
        );
        final tieRes = merger.merge(
          localRecords: local,
          remoteDocument: sameDeviceRemote,
          dirtyCodes: const {},
          deviceId: 'dev-a',
          nowUtc: nowUtc,
          isFirstSync: false,
        );
        expect(tieRes.mergedDocument.records[100001]?.isDeleted, isTrue);
      },
    );

    test(
      'emits conflict backup when locally dirty record loses to remote tombstone',
      () {
        final local = {
          111111: _record(
            code: 111111,
            head: 'Edited Offline',
            updatedAtMs: 1000,
            updatedByDevice: 'dev-a',
          ),
        };
        final remote = SyncDocument(
          writerDeviceId: 'dev-b',
          writtenAtUtc: nowUtc,
          records: {
            111111: _record(
              code: 111111,
              head: 'Deleted',
              updatedAtMs: 2000,
              updatedByDevice: 'dev-b',
              isDeleted: true,
            ),
          },
        );

        final result = merger.merge(
          localRecords: local,
          remoteDocument: remote,
          dirtyCodes: const {111111},
          deviceId: 'dev-a',
          nowUtc: nowUtc,
          isFirstSync: false,
        );

        expect(result.mergedDocument.records[111111]?.isDeleted, isTrue);
        expect(result.conflictBackups, hasLength(1));
        expect(
          result.conflictBackups.first.losingLocalRecord.head,
          'Edited Offline',
        );
        expect(result.conflictBackups.first.remoteWinner.isDeleted, isTrue);
      },
    );

    test(
      'preserves both notes on same-code offline collision during first sync',
      () {
        final local = {
          222222: _record(
            code: 222222,
            head: 'Local First Note',
            links: const ['https://local.dev'],
            updatedAtMs: 1000,
            updatedByDevice: 'dev-a',
            revision: 1,
          ),
        };
        final remote = SyncDocument(
          writerDeviceId: 'dev-b',
          writtenAtUtc: nowUtc,
          records: {
            222222: _record(
              code: 222222,
              head: 'Remote First Note',
              links: const ['https://remote.dev'],
              updatedAtMs: 2000,
              updatedByDevice: 'dev-b',
              revision: 1,
            ),
          },
        );

        final result = merger.merge(
          localRecords: local,
          remoteDocument: remote,
          dirtyCodes: const {222222},
          deviceId: 'dev-a',
          nowUtc: nowUtc,
          isFirstSync: true,
        );

        expect(result.mergedDocument.records, hasLength(2));
        final heads = result.mergedDocument.records.values
            .map((r) => r.head)
            .toSet();
        expect(heads, {'Local First Note', 'Remote First Note'});
        expect(result.shouldUpload, isTrue);
      },
    );

    test('is idempotent and upgrades schema v1 envelopes', () {
      final v1Json = '''
      {
        "app": "Memno",
        "schema_version": 1,
        "exported_at": "2026-11-16T08:00:00Z",
        "notes": [
          {
            "code": 333333,
            "head": "Backup Note",
            "links": ["https://dart.dev"],
            "liked": true,
            "date": "2026-11-16 08:00:00.000"
          }
        ]
      }
      ''';
      final remote = parseSyncDocumentJson(v1Json);
      expect(remote, isNotNull);
      expect(remote!.schemaVersion, 1);

      final first = merger.merge(
        localRecords: const {},
        remoteDocument: remote,
        dirtyCodes: const {},
        deviceId: 'dev-a',
        nowUtc: nowUtc,
        isFirstSync: true,
      );
      expect(first.shouldUpload, isTrue);

      final second = merger.merge(
        localRecords: first.mergedDocument.records,
        remoteDocument: first.mergedDocument,
        dirtyCodes: const {},
        deviceId: 'dev-a',
        nowUtc: nowUtc,
        isFirstSync: false,
      );
      expect(second.shouldUpload, isFalse);
      expect(second.recordsToApplyLocally, isEmpty);
      expect(second.mergedDocument.records, first.mergedDocument.records);
    });

    test(
      'pruneTombstones drops expired clean tombstones and keeps dirty ones',
      () {
        final oldMs = nowUtc
            .subtract(const Duration(days: 120))
            .millisecondsSinceEpoch;
        final recentMs = nowUtc
            .subtract(const Duration(days: 5))
            .millisecondsSinceEpoch;

        final result = merger.merge(
          localRecords: {
            100001: _record(code: 100001, updatedAtMs: oldMs, isDeleted: true),
            100002: _record(code: 100002, updatedAtMs: oldMs, isDeleted: true),
            100003: _record(
              code: 100003,
              updatedAtMs: recentMs,
              isDeleted: true,
            ),
          },
          remoteDocument: null,
          dirtyCodes: const {100002},
          deviceId: 'dev-a',
          nowUtc: nowUtc,
          isFirstSync: false,
        );

        expect(result.mergedDocument.records.containsKey(100001), isFalse);
        expect(result.mergedDocument.records.containsKey(100002), isTrue);
        expect(result.mergedDocument.records.containsKey(100003), isTrue);
        expect(result.prunedTombstoneCodes, [100001]);
      },
    );
  });
}
