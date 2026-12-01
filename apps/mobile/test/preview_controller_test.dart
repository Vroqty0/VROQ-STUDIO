import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/domain/playback_plan.dart';
import 'package:vroq_mobile/features/editor/preview_controller.dart';
import 'package:vroq_mobile/platform/player_bridge.dart';

class _FakePlayer implements NativePlayer {
  final calls = <String>[];
  final playlists = <List<Map<String, Object?>>>[];
  final ctrl = StreamController<NativePlayerState>.broadcast();
  (int, int)? lastSeek;
  double volume = 1;
  final beds = <List<List<Map<String, Object?>>>>[];

  @override
  int get textureId => 7;
  @override
  bool get handlesRotation => true;
  @override
  Stream<NativePlayerState> get states => ctrl.stream;

  @override
  Future<void> setPlaylist(List<Map<String, Object?>> items,
      {int index = 0, int positionUs = 0}) async {
    calls.add('setPlaylist $index $positionUs');
    playlists.add(items);
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(int index, int positionUs, {bool fast = false}) async {
    lastSeek = (index, positionUs);
    calls.add('seek $index $positionUs');
  }

  @override
  Future<void> setVolume(double v) async {
    volume = v;
  }
  @override
  Future<void> setBeds(List<List<Map<String, Object?>>> b) async {
    beds.add(b);
  }

  @override
  Future<void> dispose() async => calls.add('dispose');
}

class _FakeBridge implements PlayerBridge {
  final player = _FakePlayer();
  @override
  bool get isSupported => true;
  @override
  Future<NativePlayer> create() async => player;
}

PlaybackPlan _plan({bool muted = false}) => PlaybackPlan(
      muted: muted,
      segments: const [
        PlaybackSegment(
            kind: SegmentKind.video,
            timelineStartUs: 0,
            durationUs: 2000000,
            path: '/a.mp4',
            assetId: 'a'),
        PlaybackSegment(
            kind: SegmentKind.image,
            timelineStartUs: 2000000,
            durationUs: 3000000,
            path: '/b.jpg',
            assetId: 'b'),
      ],
    );

void main() {
  test('loads the plan, maps native positions and seeks across segments',
      () async {
    final bridge = _FakeBridge();
    final c = PreviewController(bridge);
    await c.setPlan(_plan());
    await c.ensureStarted();
    final p = bridge.player;
    expect(p.playlists.single.length, 2);
    expect(p.playlists.single[1]['path'], isNull); // still → silence

    p.ctrl.add(const NativePlayerState(index: 1, positionUs: 500000));
    await Future<void>.delayed(Duration.zero);
    expect(c.positionUs, 2500000);
    expect(c.currentSegment!.kind, SegmentKind.image);

    await c.seek(1000000);
    expect(p.lastSeek, (0, 1000000));

    // Same segments: no reload; mute only changes volume.
    await c.setPlan(_plan(muted: true));
    expect(p.playlists.length, 1);
    expect(p.volume, 0);

    p.ctrl.add(const NativePlayerState(index: 1, ended: true));
    await Future<void>.delayed(Duration.zero);
    expect(c.positionUs, 5000000);
    await c.play(); // at the end: restart from zero
    expect(p.calls.sublist(p.calls.length - 2), ['seek 0 0', 'play']);

    c.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(p.calls.last, 'dispose');
  });

  test('audio beds are sent on load and when they change', () async {
    final bridge = _FakeBridge();
    final c = PreviewController(bridge);
    await c.setPlan(_plan());
    await c.ensureStarted();
    final p = bridge.player;
    expect(p.beds.single, isEmpty);

    const bed = AudioBed(trackId: 't', segments: [
      PlaybackSegment(
          kind: SegmentKind.gap, timelineStartUs: 0, durationUs: 1000000),
      PlaybackSegment(
          kind: SegmentKind.audio,
          timelineStartUs: 1000000,
          durationUs: 2000000,
          path: '/m.mp3',
          sourceInUs: 500000,
          assetId: 'm'),
    ]);
    final withBed = PlaybackPlan(segments: _plan().segments, beds: const [bed]);
    await c.setPlan(withBed);
    expect(p.playlists.length, 1); // main playlist untouched
    expect(p.beds.length, 2);
    expect(p.beds.last.single[1],
        {'path': '/m.mp3', 'startUs': 500000, 'endUs': 2500000, 'durationUs': 2000000});

    await c.setPlan(withBed); // same beds: nothing sent
    expect(p.beds.length, 2);
    c.dispose();
  });

  test('native updates are ignored while scrubbing', () async {
    final bridge = _FakeBridge();
    final c = PreviewController(bridge);
    await c.setPlan(_plan());
    await c.ensureStarted();
    c.beginScrub();
    await c.seek(4000000, fast: true);
    bridge.player.ctrl.add(const NativePlayerState(index: 0, positionUs: 1));
    await Future<void>.delayed(Duration.zero);
    expect(c.positionUs, 4000000);
    await c.endScrub(4100000);
    expect(bridge.player.lastSeek, (1, 2100000));
    c.dispose();
  });
}
