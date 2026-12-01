import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:project_format/project_format.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late ProjectStore store;
  final shorts = TimelineSettings.forPreset(AspectPreset.portrait9x16);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vroq_test_');
    store = ProjectStore(Directory(p.join(tmp.path, 'projects')));
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('ids and validation', () {
    test('generated ids are valid and unique', () {
      final ids = List.generate(500, (_) => generateId()).toSet();
      expect(ids.length, 500);
      expect(ids.every(isValidId), isTrue);
    });

    test('path traversal ids are rejected', () {
      expect(() => store.dirFor('../etc'), throwsArgumentError);
      expect(isValidId('A' * 32), isFalse);
    });

    test('project names', () {
      expect(validateProjectName('  '), ProjectNameError.empty);
      expect(validateProjectName('x' * 81), ProjectNameError.tooLong);
      expect(validateProjectName('a/b'), ProjectNameError.invalidCharacters);
      expect(validateProjectName('Yaz Vlog — Bölüm 1'), isNull);
    });

    test('presets', () {
      expect(shorts.width, 1080);
      expect(shorts.height, 1920);
      expect(shorts.fpsNum, 30);
      expect(() => TimelineSettings.forPreset(AspectPreset.custom),
          throwsArgumentError);
      const odd = TimelineSettings(
          width: 1081,
          height: 1920,
          fpsNum: 30,
          fpsDen: 1,
          aspect: AspectPreset.custom);
      expect(odd.validate, throwsFormatException);
    });
  });

  group('manifest json', () {
    test('round trip with tracks, clips and assets', () {
      final assetId = generateId();
      final m = ProjectManifest.create(
        id: generateId(),
        name: 'Test',
        timeline: shorts,
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
      ).copyWith(
        assets: [
          AssetRef(
              id: assetId,
              kind: AssetKind.video,
              relativePath: 'assets/a.mp4',
              sha256: 'ab',
              sizeBytes: 10),
        ],
        tracks: [
          Track(
            id: generateId(),
            kind: TrackKind.video,
            name: 'V1',
            clips: [
              Clip(
                  id: generateId(),
                  assetId: assetId,
                  startUs: 1000000,
                  sourceInUs: 0,
                  durationUs: 2000000),
            ],
          ),
        ],
      );
      final text = jsonEncode(m.toJson());
      final back = ProjectManifest.fromJson(
          migrateManifestJson(jsonDecode(text) as Map<String, dynamic>));
      expect(back.id, m.id);
      expect(back.timeline, m.timeline);
      expect(back.durationUs, 3000000);
      expect(back.assets.single.sha256, 'ab');
      expect(back.createdAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
    });

    test('clip referencing unknown asset is rejected', () {
      final m = ProjectManifest.create(
              id: generateId(), name: 'X', timeline: shorts, now: DateTime.now())
          .copyWith(tracks: [
        Track(id: generateId(), kind: TrackKind.video, name: 'V', clips: [
          Clip(
              id: generateId(),
              assetId: generateId(),
              startUs: 0,
              sourceInUs: 0,
              durationUs: 1),
        ]),
      ]);
      expect(() => ProjectManifest.fromJson(m.toJson()), throwsFormatException);
    });

    test('asset path escaping the project is rejected', () {
      expect(
          () => AssetRef.fromJson({
                'id': generateId(),
                'kind': 'video',
                'relativePath': '../../secret.mp4',
              }),
          throwsFormatException);
    });

    test('newer format versions are refused', () {
      expect(() => migrateManifestJson({'formatVersion': 99}),
          throwsA(isA<UnsupportedFormatVersion>()));
      expect(() => migrateManifestJson({}), throwsFormatException);
    });
  });

  group('ProjectStore', () {
    test('create, load, save, delete', () async {
      final m = await store.create(name: ' İlk Proje ', timeline: shorts);
      expect(m.name, 'İlk Proje');
      expect(await File(p.join(store.dirFor(m.id).path, 'manifest.json')).exists(),
          isTrue);
      expect(
          await Directory(p.join(store.dirFor(m.id).path, 'assets')).exists(),
          isTrue);

      final loaded = await store.load(m.id);
      expect(loaded.recoveredFromBackup, isFalse);
      expect(loaded.manifest.name, 'İlk Proje');

      final later = DateTime.utc(2030);
      final saved =
          await store.save(loaded.manifest.copyWith(name: 'Yeni'), now: later);
      expect(saved.modifiedAt, later);
      expect((await store.load(m.id)).manifest.name, 'Yeni');
      expect(
          await File(p.join(store.dirFor(m.id).path, 'manifest.json.bak'))
              .exists(),
          isTrue);

      await store.delete(m.id);
      expect(await store.dirFor(m.id).exists(), isFalse);
      expect(await store.scan(), isEmpty);
    });

    test('recovers from a damaged manifest using the backup', () async {
      final m = await store.create(name: 'A', timeline: shorts);
      await store.save(m.copyWith(name: 'B'));
      final manifest = File(p.join(store.dirFor(m.id).path, 'manifest.json'));
      await manifest.writeAsString('{"broken": tru'); // simulated crash
      final r = await store.load(m.id);
      expect(r.recoveredFromBackup, isTrue);
      expect(r.manifest.name, 'A');
      // main manifest was restored
      expect((await store.load(m.id)).recoveredFromBackup, isFalse);
    });

    test('damaged manifest never overwrites a good backup', () async {
      final m = await store.create(name: 'A', timeline: shorts);
      await store.save(m.copyWith(name: 'B')); // bak = A
      final dir = store.dirFor(m.id).path;
      await File(p.join(dir, 'manifest.json')).writeAsString('garbage');
      await store.save(m.copyWith(name: 'C')); // must keep bak = A
      final bak = await File(p.join(dir, 'manifest.json.bak')).readAsString();
      expect(bak.contains('"name": "A"'), isTrue);
    });

    test('both files damaged -> ProjectCorruptException', () async {
      final m = await store.create(name: 'A', timeline: shorts);
      final dir = store.dirFor(m.id).path;
      await File(p.join(dir, 'manifest.json')).writeAsString('x');
      await File(p.join(dir, 'manifest.json.bak')).writeAsString('y');
      await expectLater(
          store.load(m.id), throwsA(isA<ProjectCorruptException>()));
      final scan = await store.scan();
      expect(scan.single.error, isA<ProjectCorruptException>());
    });

    test('duplicate copies assets but not cache, with new id', () async {
      final m = await store.create(name: 'Src', timeline: shorts);
      final dir = store.dirFor(m.id).path;
      await File(p.join(dir, 'assets', 'clip.bin')).writeAsBytes([1, 2, 3]);
      await Directory(p.join(dir, 'cache')).create();
      await File(p.join(dir, 'cache', 'thumb.bin')).writeAsBytes([9]);

      final d = await store.duplicate(m.id, newName: 'Src (copy)');
      expect(d.id, isNot(m.id));
      expect(d.timeline, m.timeline);
      final dd = store.dirFor(d.id).path;
      expect(await File(p.join(dd, 'assets', 'clip.bin')).readAsBytes(),
          [1, 2, 3]);
      expect(await Directory(p.join(dd, 'cache')).exists(), isFalse);
      expect((await store.scan()).length, 2);
      expect(await store.sizeOf(d.id), greaterThan(3));
    });

    test('invalid names are refused before touching disk', () async {
      await expectLater(
          store.create(name: '', timeline: shorts), throwsArgumentError);
      expect(await store.root.exists(), isFalse);
    });
  });
}
