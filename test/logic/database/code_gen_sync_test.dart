import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:memno/logic/database/code_data.dart';
import 'package:memno/logic/database/legacy_code_data_migration.dart';
import 'package:memno/logic/functionality/code_gen.dart';
import 'package:memno/logic/sync/sync_store.dart';

/// Raw writer matching the abandoned Aug 2026 sync prototype that stored a
/// String UUID in slot 5 (where the current schema expects `int?`).
final class _PrototypeLegacyAdapter extends TypeAdapter<CodeData> {
  @override
  final int typeId = 0;

  @override
  CodeData read(BinaryReader reader) => throw UnimplementedError();

  @override
  void write(BinaryWriter writer, CodeData obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.code)
      ..writeByte(1)
      ..write(obj.links)
      ..writeByte(2)
      ..write(obj.date)
      ..writeByte(3)
      ..write(obj.liked)
      ..writeByte(4)
      ..write(obj.head)
      ..writeByte(5)
      ..write('legacy-string-id-at-slot-5');
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('memno_codegen_test_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'migrates prototype slot-5 string frames and backfills metadata',
    () async {
      Hive.registerAdapter(_PrototypeLegacyAdapter(), override: true);
      final rawBox = await Hive.openBox<CodeData>('codeData');
      await rawBox.put(
        123456,
        CodeData(
          123456,
          ['https://example.com'],
          '2026-08-01 12:00:00.000',
          true,
          'Legacy Note',
        ),
      );
      await rawBox.close();

      Hive.registerAdapter(CodeDataAdapter(), override: true);
      final store = SyncStore();
      final codeGen = CodeGen(syncStore: store, autoInit: false);
      await codeGen.init();

      expect(await store.value(legacyMigrationDoneKey), '1');
      expect(codeGen.codeList, [123456]);
      expect(codeGen.getHeadForCode(123456), 'Legacy Note');
      expect(codeGen.getLinksForCode(123456), ['https://example.com']);

      final exported = codeGen.exportRecords().single;
      expect(exported.updatedAt, isNotNull);
      expect(exported.updatedBy, codeGen.deviceId);
    },
  );

  test(
    'tombstones on clearList/clearAll and guards mutations on deleted notes',
    () async {
      Hive.registerAdapter(CodeDataAdapter(), override: true);
      var ms = 1760000000000;
      final codeGen = CodeGen(
        syncStore: SyncStore(),
        now: () => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
        autoInit: false,
      );
      await codeGen.init();

      final code = await codeGen.generateCode();
      ms += 100;
      await codeGen.addLink(code, 'https://flutter.dev');
      expect(codeGen.dirtyCodes, {code});

      ms += 100;
      await codeGen.clearList(code);
      expect(codeGen.codeList, isEmpty);
      expect(codeGen.exportRecords().single.isDeleted, isTrue);

      final revAfterDelete = codeGen.exportRecords().single.revision;
      await codeGen.addLink(code, 'https://should-ignore.dev');
      expect(codeGen.exportRecords().single.revision, revAfterDelete);

      await codeGen.clearDirtyCodes();
      await codeGen.purgeTombstones([code]);
      expect(codeGen.exportRecords(), isEmpty);
    },
  );

  test(
    'applyRemoteRecords writes winners without marking them dirty',
    () async {
      Hive.registerAdapter(CodeDataAdapter(), override: true);
      final codeGen = CodeGen(syncStore: SyncStore(), autoInit: false);
      await codeGen.init();

      var localMutated = false;
      codeGen.onLocalMutation = () => localMutated = true;

      await codeGen.applyRemoteRecords([
        CodeData(
          555555,
          ['https://remote.dev'],
          '2026-11-16 10:00:00.000',
          false,
          'Remote Note',
          updatedAt: 999999,
          updatedBy: 'remote-dev',
          rev: 4,
          deleted: false,
        ),
      ]);

      expect(localMutated, isFalse);
      expect(codeGen.dirtyCodes, isEmpty);
      expect(codeGen.codeList, [555555]);
    },
  );
}
