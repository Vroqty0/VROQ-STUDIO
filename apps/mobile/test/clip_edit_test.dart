import 'package:flutter_test/flutter_test.dart';
import 'package:project_format/project_format.dart';
import 'package:vroq_mobile/domain/edit_history.dart';
import 'package:vroq_mobile/domain/timeline_ops.dart';

AssetRef _asset(AssetKind kind, {int? durationUs}) => AssetRef(
      id: generateId(),
      kind: kind,
      relativePath: 'assets/x.bin',
      media: MediaInfo(durationUs: durationUs),
    );

/// Video track with clips of [assets] back to back.
(ProjectManifest, Track) _withClips(List<AssetRef> assets) {
  var m = ProjectManifest.create(
    id: generateId(),
    name: 'T',
    timeline: TimelineSettings.forPreset(AspectPreset.portrait9x16),
    now: DateTime.utc(2026),
  ).copyWith(assets: assets);
  for (final a in assets) {
    m = appendClip(m, a, clipId: generateId());
  }
  return (m, _video(m));
}

Track _video(ProjectManifest m) =>
    m.tracks.firstWhere((t) => t.kind == TrackKind.video);

List<int> _starts(ProjectManifest m) =>
    [for (final c in _video(m).clips) c.startUs];

void main() {
  const s = 1000000;

  test('snapToFrame rounds to frame boundaries', () {
    expect(snapToFrame(0, 30, 1), 0);
    expect(snapToFrame(1000000, 30, 1), 1000000);
    expect(snapToFrame(40000, 25, 1), 40000);
    expect(snapToFrame(50000, 25, 1), 40000);
    expect(snapToFrame(61000, 25, 1), 80000);
    expect(snapToFrame(-61000, 25, 1), -80000);
    // 29.97: one frame is 33366.67 µs.
    expect(snapToFrame(33000, 30000, 1001), 33367);
    expect(snapToFrame(123, 0, 1), 123);
  });

  test('trimming the end ripples later clips and stops at the source end',
      () {
    final a = _asset(AssetKind.video, durationUs: 4 * s);
    final b = _asset(AssetKind.video, durationUs: 2 * s);
    final (m, t) = _withClips([a, b]);
    final first = t.clips.first;

    final shorter = trimClip(m, t.id, first.id, TrimEdge.end, -s);
    expect(_video(shorter).clips.first.durationUs, 3 * s);
    expect(_starts(shorter), [0, 3 * s]);

    // Cannot grow past the 4 s source.
    final longer = trimClip(shorter, t.id, first.id, TrimEdge.end, 10 * s);
    expect(_video(longer).clips.first.durationUs, 4 * s);
    expect(_starts(longer), [0, 4 * s]);

    // Cannot get shorter than the minimum.
    final tiny = trimClip(m, t.id, first.id, TrimEdge.end, -100 * s);
    expect(_video(tiny).clips.first.durationUs, kMinClipDurationUs);
    expect(() => ProjectManifest.fromJson(tiny.toJson()), returnsNormally);
  });

  test('trimming the start moves the source in point, not the clip start',
      () {
    final a = _asset(AssetKind.video, durationUs: 4 * s);
    final b = _asset(AssetKind.video, durationUs: 2 * s);
    final (m, t) = _withClips([a, b]);
    final first = t.clips.first;

    final cut = trimClip(m, t.id, first.id, TrimEdge.start, s);
    final clip = _video(cut).clips.first;
    expect(clip.startUs, 0);
    expect(clip.sourceInUs, s);
    expect(clip.durationUs, 3 * s);
    expect(_starts(cut), [0, 3 * s]);

    // Dragging back left restores, but not before the source start.
    final back = trimClip(cut, t.id, first.id, TrimEdge.start, -5 * s);
    expect(_video(back).clips.first.sourceInUs, 0);
    expect(_video(back).clips.first.durationUs, 4 * s);
  });

  test('stills stretch on either edge without a source in point', () {
    final img = _asset(AssetKind.image);
    final (m, t) = _withClips([img]);
    final clip = t.clips.single;

    final longer = trimClip(m, t.id, clip.id, TrimEdge.start, -2 * s);
    expect(_video(longer).clips.single.sourceInUs, 0);
    expect(_video(longer).clips.single.durationUs,
        kDefaultImageDurationUs + 2 * s);

    final max = trimClip(m, t.id, clip.id, TrimEdge.end, 1 << 40);
    expect(_video(max).clips.single.durationUs, kMaxImageDurationUs);
  });

  test('media of unknown length can be shortened but not extended', () {
    final clip = Clip(
        id: generateId(),
        assetId: 'x',
        startUs: 0,
        sourceInUs: 0,
        durationUs: 2 * s);
    final unknown = _asset(AssetKind.video);
    expect(clampTrimDelta(clip, unknown, TrimEdge.end, s), 0);
    expect(clampTrimDelta(clip, unknown, TrimEdge.end, -s), -s);
    expect(clampTrimDelta(clip, null, TrimEdge.start, -s), 0);
  });

  test('splitClip cuts at the playhead and keeps source continuity', () {
    final a = _asset(AssetKind.video, durationUs: 4 * s);
    final b = _asset(AssetKind.video, durationUs: 2 * s);
    final (m, t) = _withClips([a, b]);
    final first = t.clips.first;
    final newId = generateId();

    final split = splitClip(m, t.id, first.id, 3 * s ~/ 2, newClipId: newId);
    final clips = _video(split).clips;
    expect(clips.length, 3);
    expect(clips[0].id, first.id);
    expect(clips[0].durationUs, 3 * s ~/ 2);
    expect(clips[1].id, newId);
    expect(clips[1].startUs, 3 * s ~/ 2);
    expect(clips[1].sourceInUs, 3 * s ~/ 2);
    expect(clips[1].durationUs, 5 * s ~/ 2);
    expect(clips[2].startUs, 4 * s);
    expect(split.durationUs, m.durationUs);
    expect(() => ProjectManifest.fromJson(split.toJson()), returnsNormally);

    expect(
      () => splitClip(m, t.id, first.id, 10, newClipId: generateId()),
      throwsA(isA<TimelineOpException>()
          .having((e) => e.error, 'error', TimelineOpError.splitOutside)),
    );
  });

  test('locked tracks and unknown clips are refused', () {
    final a = _asset(AssetKind.video, durationUs: 4 * s);
    final (m, t) = _withClips([a]);
    final locked = m.copyWith(tracks: [
      for (final x in m.tracks) x.copyWith(locked: true),
    ]);
    expect(
      () => trimClip(locked, t.id, t.clips.single.id, TrimEdge.end, -s),
      throwsA(isA<TimelineOpException>()
          .having((e) => e.error, 'error', TimelineOpError.trackLocked)),
    );
    expect(
      () => moveClip(m, t.id, 'nope', 1),
      throwsA(isA<TimelineOpException>()
          .having((e) => e.error, 'error', TimelineOpError.noClip)),
    );
  });

  test('moveClip swaps neighbours inside the same span', () {
    final a = _asset(AssetKind.video, durationUs: 1 * s);
    final b = _asset(AssetKind.video, durationUs: 3 * s);
    final c = _asset(AssetKind.video, durationUs: 2 * s);
    final (m, t) = _withClips([a, b, c]);
    final ids = [for (final x in t.clips) x.id];

    final moved = moveClip(m, t.id, ids[0], 1);
    final v = _video(moved);
    expect(v.clips.map((x) => x.id), [ids[1], ids[0], ids[2]]);
    expect(v.clips.map((x) => x.startUs), [0, 3 * s, 4 * s]);
    expect(moved.durationUs, m.durationUs);

    // Already first / last: nothing changes.
    expect(identical(moveClip(m, t.id, ids[0], -1), m), isTrue);
    expect(identical(moveClip(m, t.id, ids[2], 1), m), isTrue);
  });

  test('clipAt finds the clip under a time', () {
    final a = _asset(AssetKind.video, durationUs: 1 * s);
    final b = _asset(AssetKind.video, durationUs: 1 * s);
    final (_, t) = _withClips([a, b]);
    expect(clipAt(t, 0)?.id, t.clips[0].id);
    expect(clipAt(t, s)?.id, t.clips[1].id);
    expect(clipAt(t, 2 * s), isNull);
  });

  test('EditHistory undoes and redoes, and a new edit clears redo', () {
    final h = EditHistory<int>(limit: 3);
    expect(h.canUndo, isFalse);
    h.record(1); // 1 -> 2
    h.record(2); // 2 -> 3
    expect(h.undo(3), 2);
    expect(h.undo(2), 1);
    expect(h.undo(1), isNull);
    expect(h.redo(1), 2);
    expect(h.canRedo, isTrue);
    h.record(2); // 2 -> 5
    expect(h.canRedo, isFalse);

    final capped = EditHistory<int>(limit: 2)
      ..record(1)
      ..record(2)
      ..record(3);
    expect(capped.undo(4), 3);
    expect(capped.undo(3), 2);
    expect(capped.undo(2), isNull);
  });
}
