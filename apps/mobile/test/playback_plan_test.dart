import 'package:flutter_test/flutter_test.dart';
import 'package:project_format/project_format.dart';
import 'package:vroq_mobile/domain/playback_plan.dart';

AssetRef _asset(AssetKind kind, String name) => AssetRef(
      id: generateId(),
      kind: kind,
      relativePath: 'assets/$name',
    );

ProjectManifest _project() => ProjectManifest.create(
      id: generateId(),
      name: 'T',
      timeline: TimelineSettings.forPreset(AspectPreset.portrait9x16),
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
        {bool hidden = false, bool muted = false}) =>
    m.copyWith(tracks: [
      for (final t in m.tracks)
        t.kind == kind
            ? t.copyWith(clips: clips, hidden: hidden, muted: muted)
            : t,
    ]);

String? _path(AssetRef a) => '/data/${a.relativePath}';

void main() {
  test('empty project gives an empty plan', () {
    final plan = buildPlaybackPlan(_project(), _path);
    expect(plan.isEmpty, isTrue);
    expect(plan.durationUs, 0);
    expect(plan.locate(5), (index: 0, offsetUs: 0));
  });

  test('video track: clips, stills and gaps in order', () {
    final v = _asset(AssetKind.video, 'a.mp4');
    final img = _asset(AssetKind.image, 'b.jpg');
    var m = _project().copyWith(assets: [v, img]);
    m = _with(m, TrackKind.video, [
      _clip(img, 3000000, 1000000),
      _clip(v, 1000000, 2000000, inUs: 500000),
    ]);
    final plan = buildPlaybackPlan(m, _path);
    expect(plan.segments.map((s) => s.kind),
        [SegmentKind.gap, SegmentKind.video, SegmentKind.image]);
    expect(plan.segments[0].durationUs, 1000000);
    expect(plan.segments[1].path, '/data/assets/a.mp4');
    expect(plan.segments[1].toChannel(), {
      'path': '/data/assets/a.mp4',
      'startUs': 500000,
      'endUs': 2500000,
      'durationUs': 2000000,
    });
    // Stills play silence natively; the picture is drawn by Flutter.
    expect(plan.segments[2].toChannel()['path'], isNull);
    expect(plan.durationUs, 4000000);
  });

  test('overlapping clips are cut, never overlapped', () {
    final a = _asset(AssetKind.video, 'a.mp4');
    final b = _asset(AssetKind.video, 'b.mp4');
    var m = _project().copyWith(assets: [a, b]);
    m = _with(m, TrackKind.video, [
      _clip(a, 0, 3000000),
      _clip(b, 2000000, 2000000),
    ]);
    final plan = buildPlaybackPlan(m, _path);
    expect(plan.segments.map((s) => (s.timelineStartUs, s.durationUs)),
        [(0, 2000000), (2000000, 2000000)]);
  });

  test('hidden video falls back to audio; muting is carried', () {
    final v = _asset(AssetKind.video, 'a.mp4');
    final au = _asset(AssetKind.audio, 'c.m4a');
    var m = _project().copyWith(assets: [v, au]);
    m = _with(m, TrackKind.video, [_clip(v, 0, 1000)], hidden: true);
    m = _with(m, TrackKind.audio, [_clip(au, 0, 5000)], muted: true);
    final plan = buildPlaybackPlan(m, _path);
    expect(plan.segments.single.kind, SegmentKind.audio);
    expect(plan.muted, isTrue);
  });

  test('missing files keep timing as black gaps', () {
    final v = _asset(AssetKind.video, 'a.mp4');
    var m = _project().copyWith(assets: [v]);
    m = _with(m, TrackKind.video, [_clip(v, 0, 1000)]);
    final plan = buildPlaybackPlan(m, (_) => null);
    expect(plan.segments.single.kind, SegmentKind.gap);
    expect(plan.durationUs, 1000);
  });

  test('locate and timelineTimeAt are inverse and clamped', () {
    final v = _asset(AssetKind.video, 'a.mp4');
    var m = _project().copyWith(assets: [v]);
    m = _with(m, TrackKind.video, [
      _clip(v, 0, 1000),
      _clip(v, 1000, 2000),
      _clip(v, 5000, 1000),
    ]);
    final plan = buildPlaybackPlan(m, _path);
    expect(plan.segments.length, 4); // includes the 3000..5000 gap
    for (final t in [0, 999, 1000, 2999, 3000, 4500, 5000, 5999]) {
      final l = plan.locate(t);
      expect(plan.timelineTimeAt(l.index, l.offsetUs), t, reason: 't=$t');
    }
    expect(plan.locate(-5), (index: 0, offsetUs: 0));
    expect(plan.locate(99999), (index: 3, offsetUs: 1000));
    expect(plan.timelineTimeAt(9, 0), 5000);
    expect(plan.segmentAt(4000)!.kind, SegmentKind.gap);
  });

  test('sameSegments ignores mute changes', () {
    final v = _asset(AssetKind.video, 'a.mp4');
    var m = _project().copyWith(assets: [v]);
    m = _with(m, TrackKind.video, [_clip(v, 0, 1000)]);
    final a = buildPlaybackPlan(m, _path);
    final b = buildPlaybackPlan(
        _with(m, TrackKind.video, [_clip(v, 0, 1000)], muted: true), _path);
    // A new clip id with the same timing needs no reload; mute is separate.
    expect(a.sameSegments(b), isTrue);
    expect(a.muted, isFalse);
    expect(b.muted, isTrue);
    final c = buildPlaybackPlan(
        _with(m, TrackKind.video, [_clip(v, 0, 1000, inUs: 10)]), _path);
    expect(a.sameSegments(c), isFalse);
  });
}
