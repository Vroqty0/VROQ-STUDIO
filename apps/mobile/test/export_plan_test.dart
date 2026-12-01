import 'package:flutter_test/flutter_test.dart';
import 'package:project_format/project_format.dart';
import 'package:vroq_mobile/domain/export_plan.dart';
import 'package:vroq_mobile/domain/playback_plan.dart';

AssetRef _asset(AssetKind kind, String name) => AssetRef(
      id: generateId(),
      kind: kind,
      relativePath: 'assets/$name',
    );

ProjectManifest _project({
  AspectPreset preset = AspectPreset.portrait9x16,
  int fps = 30,
  String name = 'My film',
}) =>
    ProjectManifest.create(
      id: generateId(),
      name: name,
      timeline: TimelineSettings.forPreset(preset, fps: fps),
      now: DateTime.utc(2026),
    );

Clip _clip(AssetRef a, int start, int dur, {int inUs = 0}) => Clip(
      id: generateId(),
      assetId: a.id,
      startUs: start,
      sourceInUs: inUs,
      durationUs: dur,
    );

ProjectManifest _with(ProjectManifest m, TrackKind kind, List<Clip> clips,
        List<AssetRef> assets,
        {bool hidden = false, bool muted = false}) =>
    m.copyWith(
      assets: assets,
      tracks: [
        for (final t in m.tracks)
          t.kind == kind
              ? t.copyWith(clips: clips, hidden: hidden, muted: muted)
              : t,
      ],
    );

String? _path(AssetRef a) => '/data/${a.relativePath}';

ExportRequest _export(ProjectManifest m,
        {ExportQuality quality = ExportQuality.full,
        String? Function(AssetRef)? pathFor}) =>
    buildExportRequest(m, buildPlaybackPlan(m, pathFor ?? _path),
        quality: quality);

void main() {
  const s = 1000000;

  test('empty timeline cannot be exported', () {
    expect(
      () => _export(_project()),
      throwsA(isA<ExportUnavailable>()
          .having((e) => e.reason, 'reason', ExportBlocker.empty)),
    );
  });

  test('audio-only timeline becomes an M4A of the audio track', () {
    final a = _asset(AssetKind.audio, 'a.m4a');
    final m = _with(_project(), TrackKind.audio, [_clip(a, s, 2 * s)], [a]);
    final r = _export(m);
    expect(r.audioOnly, isTrue);
    expect(r.fileName, 'My film.m4a');
    expect(r.items, [
      const ExportItem.gap(s),
      const ExportItem.audio('/data/assets/a.m4a', 0, 2 * s),
    ]);
    expect(r.toChannel()['mode'], 'audio');
    expect(r.items[1].toChannel(), {
      'kind': 'audio',
      'durationUs': 2 * s,
      'path': '/data/assets/a.m4a',
      'startUs': 0,
      'endUs': 2 * s,
    });
  });

  test('muted audio-only timeline is refused', () {
    final a = _asset(AssetKind.audio, 'a.m4a');
    final m = _with(_project(), TrackKind.audio, [_clip(a, 0, 2 * s)], [a],
        muted: true);
    expect(
      () => _export(m),
      throwsA(isA<ExportUnavailable>()
          .having((e) => e.reason, 'reason', ExportBlocker.nothingAudible)),
    );
  });

  test('other audio tracks are mixed in and cut at the picture end', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final a = _asset(AssetKind.audio, 'music.mp3');
    final b = _asset(AssetKind.audio, 'voice.m4a');
    var m = _project().copyWith(assets: [v, a, b]);
    final music = m.tracks.firstWhere((t) => t.kind == TrackKind.audio);
    m = m.copyWith(tracks: [
      for (final t in m.tracks)
        if (t.kind == TrackKind.video)
          t.copyWith(clips: [_clip(v, 0, 3 * s)])
        else
          t.copyWith(clips: [_clip(a, s, 5 * s, inUs: 2 * s)]),
      Track(
          id: generateId(),
          kind: TrackKind.audio,
          name: 'Voice',
          clips: [_clip(b, 0, s)]),
      Track(
          id: generateId(),
          kind: TrackKind.audio,
          name: 'Muted',
          muted: true,
          clips: [_clip(b, 0, s)]),
      Track(
          id: generateId(),
          kind: TrackKind.audio,
          name: 'After the end',
          clips: [_clip(b, 4 * s, s)]),
    ]);
    final plan = buildPlaybackPlan(m, _path);
    expect(plan.beds.length, 2); // muted and out-of-range tracks dropped
    expect(plan.beds.first.trackId, music.id);
    final r = buildExportRequest(m, plan);
    expect(r.audioOnly, isFalse);
    expect(r.hasSound, isTrue);
    expect(r.beds, [
      [
        const ExportItem.gap(s),
        const ExportItem.audio('/data/assets/music.mp3', 2 * s, 2 * s),
      ],
      [const ExportItem.audio('/data/assets/voice.m4a', 0, s)],
    ]);
    expect((r.toChannel()['beds'] as List).length, 2);
  });

  test('muted picture track with music still has sound', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final a = _asset(AssetKind.audio, 'music.mp3');
    var m = _project().copyWith(assets: [v, a]);
    m = m.copyWith(tracks: [
      for (final t in m.tracks)
        t.kind == TrackKind.video
            ? t.copyWith(clips: [_clip(v, 0, 2 * s)], muted: true)
            : t.copyWith(clips: [_clip(a, 0, 2 * s)]),
    ]);
    final r = _export(m);
    expect(r.muted, isTrue);
    expect(r.hasSound, isTrue);
  });

  test('audio-only export mixes every unmuted audio track', () {
    final a = _asset(AssetKind.audio, 'a.m4a');
    final b = _asset(AssetKind.audio, 'b.m4a');
    var m = _project().copyWith(assets: [a, b]);
    m = m.copyWith(tracks: [
      ...m.tracks.map((t) =>
          t.kind == TrackKind.audio ? t.copyWith(clips: [_clip(a, 0, s)]) : t),
      Track(
          id: generateId(),
          kind: TrackKind.audio,
          name: 'B',
          clips: [_clip(b, 2 * s, 3 * s)]),
    ]);
    final plan = buildPlaybackPlan(m, _path);
    // The preview plays until the longest track ends.
    expect(plan.durationUs, 5 * s);
    final r = buildExportRequest(m, plan);
    expect(r.audioOnly, isTrue);
    expect(r.items, [const ExportItem.audio('/data/assets/a.m4a', 0, s)]);
    expect(r.beds, [
      [
        const ExportItem.gap(2 * s),
        const ExportItem.audio('/data/assets/b.m4a', 0, 3 * s),
      ],
    ]);
    expect(r.durationUs, 5 * s);
  });

  test('hidden video track falls back to audio and is refused', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final m = _with(_project(), TrackKind.video, [_clip(v, 0, s)], [v],
        hidden: true);
    expect(() => _export(m), throwsA(isA<ExportUnavailable>()));
  });

  test('video, gap and still keep timeline order and source ranges', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final p = _asset(AssetKind.image, 'p.jpg');
    final m = _with(
      _project(),
      TrackKind.video,
      [_clip(v, s, 2 * s, inUs: 500000), _clip(p, 4 * s, 3 * s)],
      [v, p],
    );
    final r = _export(m);
    expect(r.items, [
      const ExportItem.gap(s),
      const ExportItem.video('/data/assets/v.mp4', 500000, 2 * s),
      const ExportItem.gap(s),
      const ExportItem.image('/data/assets/p.jpg', 3 * s),
    ]);
    expect(r.durationUs, 7 * s);
    expect(r.items[1].toChannel(), {
      'kind': 'video',
      'durationUs': 2 * s,
      'path': '/data/assets/v.mp4',
      'startUs': 500000,
      'endUs': 2500000,
    });
    expect(r.items.first.toChannel(), {'kind': 'gap', 'durationUs': s});
  });

  test('trailing gaps are dropped, overlaps are cut like the preview', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final w = _asset(AssetKind.video, 'w.mp4');
    final m = _with(
      _project(),
      TrackKind.video,
      [_clip(v, 0, 3 * s), _clip(w, 2 * s, s)],
      [v, w],
    );
    final r = _export(m);
    expect(r.items, [
      const ExportItem.video('/data/assets/v.mp4', 0, 2 * s),
      const ExportItem.video('/data/assets/w.mp4', 0, s),
    ]);
  });

  test('missing files become black gaps; all-missing is refused', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final gone = _asset(AssetKind.video, 'gone.mp4');
    String? pathFor(AssetRef a) => a.id == gone.id ? null : _path(a);
    final m = _with(
      _project(),
      TrackKind.video,
      [_clip(gone, 0, s), _clip(v, s, s)],
      [v, gone],
    );
    expect(_export(m, pathFor: pathFor).items, [
      const ExportItem.gap(s),
      const ExportItem.video('/data/assets/v.mp4', 0, s),
    ]);

    final only = _with(_project(), TrackKind.video, [_clip(gone, 0, s)], [gone]);
    expect(
      () => _export(only, pathFor: pathFor),
      throwsA(isA<ExportUnavailable>()
          .having((e) => e.reason, 'reason', ExportBlocker.nothingVisible)),
    );
  });

  test('slivers under 1 ms are folded into the next gap', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final m = _with(
      _project(),
      TrackKind.video,
      [_clip(v, 0, 500), _clip(v, 1000, s), _clip(v, 3 * s, s)],
      [v],
    );
    final r = _export(m);
    // 0..500 sliver + 500..1000 gap = 1000 µs, kept as one gap.
    expect(r.items.first, const ExportItem.gap(1000));
    expect(r.items[1], const ExportItem.video('/data/assets/v.mp4', 0, s));
    expect(r.items[2].kind, 'gap');
    expect(r.durationUs, 4 * s);
  });

  test('muted track exports without sound', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final m = _with(_project(), TrackKind.video, [_clip(v, 0, s)], [v],
        muted: true);
    expect(_export(m).muted, isTrue);
    expect(_export(m).toChannel()['muted'], isTrue);
  });

  test('output sizes are even and 720p scales the short side', () {
    final portrait = TimelineSettings.forPreset(AspectPreset.portrait9x16);
    expect(exportSize(portrait, ExportQuality.full), (width: 1080, height: 1920));
    expect(exportSize(portrait, ExportQuality.hd720), (width: 720, height: 1280));
    final wide = TimelineSettings.forPreset(AspectPreset.landscape16x9);
    expect(exportSize(wide, ExportQuality.hd720), (width: 1280, height: 720));
    const odd = TimelineSettings(
        width: 1001,
        height: 1001,
        fpsNum: 30,
        fpsDen: 1,
        aspect: AspectPreset.custom);
    expect(exportSize(odd, ExportQuality.full), (width: 1000, height: 1000));
    const small = TimelineSettings(
        width: 640,
        height: 480,
        fpsNum: 30,
        fpsDen: 1,
        aspect: AspectPreset.custom);
    expect(exportSize(small, ExportQuality.hd720), (width: 640, height: 480));
  });

  test('frame rate is rounded to whole frames', () {
    expect(exportFps(TimelineSettings.forPreset(AspectPreset.square1x1, fps: 60)), 60);
    const ntsc = TimelineSettings(
        width: 1920,
        height: 1080,
        fpsNum: 30000,
        fpsDen: 1001,
        aspect: AspectPreset.custom);
    expect(exportFps(ntsc), 30);
  });

  test('file names are safe', () {
    expect(exportFileName('My film'), 'My film.mp4');
    expect(exportFileName('a/b:c*?'), 'a_b_c__.mp4');
    expect(exportFileName('...hidden'), 'hidden.mp4');
    expect(exportFileName('   '), 'VROQ.mp4');
    expect(exportFileName('x' * 100).length, 64);
    expect(exportFileName('Song', extension: 'm4a'), 'Song.m4a');
  });

  test('project bitrate setting is passed on when set', () {
    final v = _asset(AssetKind.video, 'v.mp4');
    final m = _with(_project(), TrackKind.video, [_clip(v, 0, s)], [v]);
    expect(_export(m).videoBitrateBps, isNull);
    expect(_export(m).toChannel().containsKey('videoBitrateBps'), isFalse);
    final custom = m.copyWith(
        exportSettings: const ExportSettings(videoBitrateKbps: 8000));
    expect(_export(custom).videoBitrateBps, 8000000);
  });
}
