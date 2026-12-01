import 'package:flutter_test/flutter_test.dart';
import 'package:project_format/project_format.dart';
import 'package:vroq_mobile/core/format.dart';
import 'package:vroq_mobile/domain/timeline_ops.dart';
import 'package:vroq_mobile/platform/media_bridge.dart';

AssetRef _asset(AssetKind kind, {int? durationUs}) => AssetRef(
      id: generateId(),
      kind: kind,
      relativePath: 'assets/x.bin',
      media: MediaInfo(durationUs: durationUs),
    );

ProjectManifest _project() => ProjectManifest.create(
      id: generateId(),
      name: 'T',
      timeline: TimelineSettings.forPreset(AspectPreset.portrait9x16),
      now: DateTime.utc(2026),
    );

void main() {
  test('extensionFor prefers a sane name extension, then MIME', () {
    expect(extensionFor('Clip.MOV', 'video/mp4'), 'mov');
    expect(extensionFor('noext', 'video/mp4'), 'mp4');
    expect(extensionFor('weird.name.<>', 'audio/mpeg'), 'mp3');
    expect(extensionFor('.hidden', null), 'bin');
    expect(extensionFor('x', 'application/octet-stream'), 'bin');
  });

  test('appendClip places clips back to back on the right track', () {
    final v = _asset(AssetKind.video, durationUs: 2000000);
    final img = _asset(AssetKind.image);
    final au = _asset(AssetKind.audio, durationUs: 5000000);
    var m = _project().copyWith(assets: [v, img, au]);

    m = appendClip(m, v, clipId: generateId());
    m = appendClip(m, img, clipId: generateId());
    m = appendClip(m, au, clipId: generateId());

    final video = m.tracks.firstWhere((t) => t.kind == TrackKind.video);
    final audio = m.tracks.firstWhere((t) => t.kind == TrackKind.audio);
    expect(video.clips.map((c) => c.startUs), [0, 2000000]);
    expect(video.clips[1].durationUs, kDefaultImageDurationUs);
    expect(audio.clips.single.durationUs, 5000000);
    expect(m.durationUs, 5000000);
  });

  test('appendClip reports locked tracks and unknown durations', () {
    final v = _asset(AssetKind.video, durationUs: 1000);
    final base = _project().copyWith(assets: [v]);
    final locked = base.copyWith(tracks: [
      for (final t in base.tracks) t.copyWith(locked: true),
    ]);
    expect(
      () => appendClip(locked, v, clipId: generateId()),
      throwsA(isA<TimelineOpException>()
          .having((e) => e.error, 'error', TimelineOpError.trackLocked)),
    );
    expect(
      () => appendClip(base, _asset(AssetKind.video), clipId: generateId()),
      throwsA(isA<TimelineOpException>()
          .having((e) => e.error, 'error', TimelineOpError.noDuration)),
    );
  });

  test('removeClip ripples later clips; withoutAsset drops its clips', () {
    final a = _asset(AssetKind.video, durationUs: 1000000);
    final b = _asset(AssetKind.video, durationUs: 2000000);
    var m = _project().copyWith(assets: [a, b]);
    m = appendClip(m, a, clipId: generateId());
    m = appendClip(m, b, clipId: generateId());
    m = appendClip(m, a, clipId: generateId());
    final track = m.tracks.firstWhere((t) => t.kind == TrackKind.video);
    expect(track.clips.map((c) => c.startUs), [0, 1000000, 3000000]);

    final afterRemove = removeClip(m, track.id, track.clips.first.id);
    final t2 = afterRemove.tracks.firstWhere((t) => t.id == track.id);
    expect(t2.clips.map((c) => c.startUs), [0, 2000000]);
    expect(tracksDiffer(m.tracks, afterRemove.tracks), isTrue);
    expect(tracksDiffer(m.tracks, m.tracks), isFalse);

    expect(clipsUsing(m, a.id), 2);
    final noA = withoutAsset(m, a.id);
    expect(noA.assets.map((x) => x.id), [b.id]);
    final t3 = noA.tracks.firstWhere((t) => t.id == track.id);
    expect(t3.clips.single.assetId, b.id);
    expect(t3.clips.single.startUs, 0);
    // The result must still be a valid manifest.
    expect(() => ProjectManifest.fromJson(noA.toJson()), returnsNormally);
  });

  test('ProbedMedia parses the native map defensively', () {
    final p = ProbedMedia.fromMap({
      'kind': 'video',
      'durationUs': 1500000,
      'width': 1920,
      'height': 1080,
      'rotation': 90,
      'frameRate': 30,
      'videoCodec': 'video/avc',
      'bitrate': -1,
      'sizeBytes': 42,
      'thumb': true,
    });
    expect(p.kind, AssetKind.video);
    expect(p.info.frameRate, 30.0);
    expect(p.info.displayWidth, 1080);
    expect(p.info.bitrateBps, isNull);
    expect(p.hasThumbnail, isTrue);
    expect(() => ProbedMedia.fromMap({'kind': 'font'}), throwsFormatException);
  });

  test('formatDurationUs', () {
    expect(formatDurationUs(0), '0:00');
    expect(formatDurationUs(61500000), '1:02');
    expect(formatDurationUs(3600000000), '1:00:00');
    expect(formatDurationUs(61540000, tenths: true), '1:01.5');
    expect(formatDurationUs(0, tenths: true), '0:00.0');
  });
}
