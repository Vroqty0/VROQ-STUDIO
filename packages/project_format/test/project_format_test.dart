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

  group('media metadata', () {
    Map<String, dynamic> encode(ProjectManifest m) =>
        jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>;

    test('MediaInfo and name survive a round trip', () {
      final a = AssetRef(
        id: generateId(),
        kind: AssetKind.video,
        relativePath: 'assets/x.mp4',
        name: 'Tatil videosu.mp4',
        sizeBytes: 1234,
        media: const MediaInfo(
          durationUs: 12500000,
          width: 1920,
          height: 1080,
          rotation: 90,
          frameRate: 29.97,
          videoCodec: 'video/avc',
          audioCodec: 'audio/mp4a-latm',
          sampleRate: 48000,
          channels: 2,
          bitrateBps: 8000000,
          mimeType: 'video/mp4',
        ),
      );
      final m = ProjectManifest.create(
        id: generateId(),
        name: 'M',
        timeline: shorts,
        now: DateTime.utc(2026),
      ).copyWith(assets: [a]);
      final back = ProjectManifest.fromJson(encode(m)).assets.single;
      expect(back.name, 'Tatil videosu.mp4');
      expect(back.displayName, 'Tatil videosu.mp4');
      final info = back.media!;
      expect(info.durationUs, 12500000);
      expect(info.frameRate, closeTo(29.97, 1e-9));
      expect(info.rotation, 90);
      expect(info.displayWidth, 1080);
      expect(info.displayHeight, 1920);
      expect(info.channels, 2);
    });

    test('legacy assets without media still load; int frameRate accepted', () {
      final json = {
        'id': generateId(),
        'kind': 'audio',
        'relativePath': 'assets/a.mp3',
      };
      final a = AssetRef.fromJson(json);
      expect(a.media, isNull);
      expect(a.displayName, 'a.mp3');
      final info = MediaInfo.fromJson({'frameRate': 30, 'durationUs': 5});
      expect(info.frameRate, 30.0);
    });

    test('invalid metadata is rejected', () {
      expect(() => MediaInfo.fromJson({'rotation': 45}), throwsFormatException);
      expect(() => MediaInfo.fromJson({'frameRate': -1}), throwsFormatException);
      expect(() => MediaInfo.fromJson({'width': -2}), throwsFormatException);
      for (final bad in [
        '../x.mp4',
        'assets/../../x',
        '/abs.mp4',
        'assets\\x.mp4',
        'C:/x.mp4',
        'assets//x.mp4',
        '',
      ]) {
        expect(
            () => AssetRef.fromJson({
                  'id': generateId(),
                  'kind': 'video',
                  'relativePath': bad,
                }),
            throwsFormatException,
            reason: bad);
      }
    });
  });

  group('ProjectStore media files', () {
    test('asset paths are sanitised', () {
      final id = generateId();
      expect(ProjectStore.assetRelativePath(id, 'MP4'), 'assets/$id.mp4');
      expect(ProjectStore.assetRelativePath(id, '.mov'), 'assets/$id.mov');
      expect(ProjectStore.assetRelativePath(id, '../x'), 'assets/$id.bin');
      expect(ProjectStore.assetRelativePath(id, ''), 'assets/$id.bin');
      expect(() => ProjectStore.assetRelativePath('../x', 'mp4'),
          throwsArgumentError);
    });

    test('fileIn refuses paths that leave the project', () async {
      final m = await store.create(name: 'P', timeline: shorts);
      expect(() => store.fileIn(m.id, '../other/manifest.json'),
          throwsArgumentError);
      expect(store.fileIn(m.id, 'assets/a.mp4').path,
          p.join(store.dirFor(m.id).path, 'assets', 'a.mp4'));
      expect(() => store.thumbnailFile(m.id, 'nope'), throwsArgumentError);
      expect(() => store.waveformFile(m.id, 'nope'), throwsArgumentError);
    });

    test('deleteAssetFiles removes copy and thumbnail; partials cleaned',
        () async {
      final m = await store.create(name: 'P', timeline: shorts);
      await store.ensureMediaDirs(m.id);
      final assetId = generateId();
      final rel = ProjectStore.assetRelativePath(assetId, 'mp4');
      final a = AssetRef(id: assetId, kind: AssetKind.video, relativePath: rel);
      await store.assetFile(m.id, a).writeAsBytes([1, 2]);
      await store.thumbnailFile(m.id, assetId).writeAsBytes([3]);
      final wave = store.waveformFile(m.id, assetId);
      await wave.parent.create(recursive: true);
      await wave.writeAsBytes([9, 9]);
      final keep = File(p.join(store.dirFor(m.id).path, 'assets', 'keep.mp4'));
      await keep.writeAsBytes([4]);
      final partial = File('${keep.path}${ProjectStore.partialSuffix}');
      await partial.writeAsBytes([5]);

      await store.deleteAssetFiles(m.id, a);
      expect(await store.assetFile(m.id, a).exists(), isFalse);
      expect(await store.thumbnailFile(m.id, assetId).exists(), isFalse);
      expect(await wave.exists(), isFalse);
      expect(await keep.exists(), isTrue);

      expect(await store.cleanupPartials(m.id), 1);
      expect(await partial.exists(), isFalse);
      expect(await keep.exists(), isTrue);
    });
  });
}
