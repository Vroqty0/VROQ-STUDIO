import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/playback_plan.dart';
import '../../platform/player_bridge.dart';

/// Connects a [PlaybackPlan] to a native player and exposes timeline-level
/// playback state (position in timeline µs, playing, current segment).
class PreviewController extends ChangeNotifier {
  PreviewController(this._bridge);

  final PlayerBridge _bridge;
  NativePlayer? _player;
  StreamSubscription<NativePlayerState>? _sub;
  bool _disposed = false;
  bool _creating = false;

  PlaybackPlan _plan = PlaybackPlan.empty;
  int _positionUs = 0;
  bool _playing = false;
  bool _buffering = false;
  bool _scrubbing = false;
  bool _hasFrame = false;
  String? _error;
  NativePlayerState _native = const NativePlayerState();

  bool get isSupported => _bridge.isSupported;
  bool get isReady => _player != null;
  int? get textureId => _player?.textureId;
  bool get handlesRotation => _player?.handlesRotation ?? true;

  PlaybackPlan get plan => _plan;
  int get positionUs => _positionUs;
  int get durationUs => _plan.durationUs;
  bool get isPlaying => _playing;
  bool get isBuffering => _buffering;
  String? get error => _error;

  /// Segment under the playhead (null when the plan is empty).
  PlaybackSegment? get currentSegment => _plan.segmentAt(_positionUs);

  /// True once the native player has drawn a frame of the current video.
  bool get showsVideo =>
      _hasFrame &&
      currentSegment?.kind == SegmentKind.video &&
      _native.width > 0 &&
      _native.height > 0;

  int get videoWidth => _native.width;
  int get videoHeight => _native.height;
  int get rotation => _native.rotation;

  /// Creates the native player once; safe to call repeatedly.
  Future<void> ensureStarted() async {
    if (_player != null || _creating || !_bridge.isSupported) return;
    _creating = true;
    try {
      final p = await _bridge.create();
      if (_disposed) {
        await p.dispose();
        return;
      }
      _player = p;
      _sub = p.states.listen(_onState);
      await _load(_plan, _positionUs);
    } catch (e) {
      _error = '$e';
    } finally {
      _creating = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Applies a new plan; reloads the native playlist only if segments
  /// changed, keeping the playhead where it was (clamped).
  Future<void> setPlan(PlaybackPlan plan) async {
    final old = _plan;
    _plan = plan;
    if (_positionUs > plan.durationUs) _positionUs = plan.durationUs;
    if (!old.sameSegments(plan)) {
      await _load(plan, _positionUs);
    } else {
      if (old.muted != plan.muted) {
        await _player?.setVolume(plan.muted ? 0 : 1);
      }
      if (!old.sameBeds(plan)) {
        await _player?.setBeds([for (final b in plan.beds) b.toChannel()]);
      }
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _load(PlaybackPlan plan, int atUs) async {
    final p = _player;
    if (p == null) return;
    _hasFrame = false;
    _playing = false;
    _error = null;
    final at = plan.locate(atUs);
    await p.setPlaylist(
      [for (final s in plan.segments) s.toChannel()],
      index: at.index,
      positionUs: at.offsetUs,
    );
    await p.setVolume(plan.muted ? 0 : 1);
    await p.setBeds([for (final b in plan.beds) b.toChannel()]);
  }

  void _onState(NativePlayerState s) {
    if (_disposed) return;
    _native = s;
    _playing = s.playing;
    _buffering = s.buffering;
    if (s.firstFrame) _hasFrame = true;
    if (s.error != null) {
      _error = s.error;
      _playing = false;
    }
    if (!_scrubbing && _plan.segments.isNotEmpty) {
      _positionUs = s.ended
          ? _plan.durationUs
          : _plan.timelineTimeAt(s.index, s.positionUs);
    }
    notifyListeners();
  }

  Future<void> play() async {
    if (_plan.isEmpty) return;
    if (_positionUs >= _plan.durationUs) await seek(0);
    await _player?.play();
  }

  Future<void> pause() async {
    await _player?.pause();
  }

  Future<void> toggle() => _playing ? pause() : play();

  /// Moves the playhead. [fast] snaps to key frames (while dragging).
  Future<void> seek(int timelineUs, {bool fast = false}) async {
    _positionUs = timelineUs.clamp(0, _plan.durationUs);
    notifyListeners();
    final at = _plan.locate(_positionUs);
    await _player?.seek(at.index, at.offsetUs, fast: fast);
  }

  void beginScrub() => _scrubbing = true;

  Future<void> endScrub(int timelineUs) async {
    _scrubbing = false;
    await seek(timelineUs);
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    final p = _player;
    _player = null;
    if (p != null) unawaited(p.dispose());
    super.dispose();
  }
}
