import 'dart:async';

import 'package:flutter/services.dart';

/// One state report from the native preview player.
class NativePlayerState {
  const NativePlayerState({
    this.index = 0,
    this.positionUs = 0,
    this.playing = false,
    this.buffering = false,
    this.ended = false,
    this.width = 0,
    this.height = 0,
    this.rotation = 0,
    this.firstFrame = false,
    this.error,
  });

  final int index;
  final int positionUs;
  final bool playing;
  final bool buffering;
  final bool ended;

  /// Decoded video size before rotation (0 when no video is showing).
  final int width;
  final int height;

  /// Clockwise degrees Flutter still has to rotate the texture by.
  final int rotation;
  final bool firstFrame;
  final String? error;

  static int _int(Object? v) => v is int ? v : 0;

  factory NativePlayerState.fromMap(Map<Object?, Object?> m) =>
      NativePlayerState(
        index: _int(m['index']),
        positionUs: _int(m['positionUs']),
        playing: m['playing'] == true,
        buffering: m['buffering'] == true,
        ended: m['ended'] == true,
        width: _int(m['width']),
        height: _int(m['height']),
        rotation: _int(m['rotation']),
        firstFrame: m['firstFrame'] == true,
        error: m['error'] as String?,
      );
}

/// A native player that draws into a Flutter texture.
abstract class NativePlayer {
  int get textureId;

  /// Whether the platform already rotates the texture content.
  bool get handlesRotation;
  Stream<NativePlayerState> get states;

  Future<void> setPlaylist(List<Map<String, Object?>> items,
      {int index = 0, int positionUs = 0});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(int index, int positionUs, {bool fast = false});
  Future<void> setVolume(double volume);

  /// Extra audio tracks played in sync with the playlist. Each bed is a
  /// gap-free list of segments from timeline 0 (same map shape as the
  /// playlist items). An empty list removes them.
  Future<void> setBeds(List<List<Map<String, Object?>>> beds);
  Future<void> dispose();
}

/// Dart side of the "vroq/player" channel (PlayerBridge.kt on Android).
abstract class PlayerBridge {
  bool get isSupported;
  Future<NativePlayer> create();
}

class AndroidPlayerBridge implements PlayerBridge {
  AndroidPlayerBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('vroq/player');
  final Map<int, _AndroidPlayer> _players = {};

  @override
  bool get isSupported => true;

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'state') return;
    final args = call.arguments;
    if (args is! Map<Object?, Object?>) return;
    final p = _players[args['id']];
    p?._states.add(NativePlayerState.fromMap(args));
  }

  @override
  Future<NativePlayer> create() async {
    final r = await _channel.invokeMapMethod<Object?, Object?>('create');
    final id = r?['id'];
    if (id is! int) throw const FormatException('Player was not created');
    final p = _AndroidPlayer(this, id, r?['handlesRotation'] == true);
    _players[id] = p;
    return p;
  }
}

class _AndroidPlayer implements NativePlayer {
  _AndroidPlayer(this._bridge, this.textureId, this.handlesRotation);

  final AndroidPlayerBridge _bridge;
  @override
  final int textureId;
  @override
  final bool handlesRotation;
  final StreamController<NativePlayerState> _states =
      StreamController.broadcast();
  bool _disposed = false;

  @override
  Stream<NativePlayerState> get states => _states.stream;

  Future<void> _call(String method, [Map<String, Object?> args = const {}]) {
    if (_disposed) return Future.value();
    return AndroidPlayerBridge._channel
        .invokeMethod<void>(method, {'id': textureId, ...args});
  }

  @override
  Future<void> setPlaylist(List<Map<String, Object?>> items,
          {int index = 0, int positionUs = 0}) =>
      _call('setPlaylist',
          {'items': items, 'index': index, 'positionUs': positionUs});

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> seek(int index, int positionUs, {bool fast = false}) =>
      _call('seek', {'index': index, 'positionUs': positionUs, 'fast': fast});

  @override
  Future<void> setVolume(double volume) =>
      _call('setVolume', {'volume': volume});

  @override
  Future<void> setBeds(List<List<Map<String, Object?>>> beds) =>
      _call('setBeds', {'beds': beds});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _call('dispose');
    _disposed = true;
    _bridge._players.remove(textureId);
    await _states.close();
  }
}

/// Used where no native player exists yet (desktop, tests).
class UnsupportedPlayerBridge implements PlayerBridge {
  const UnsupportedPlayerBridge();

  @override
  bool get isSupported => false;

  @override
  Future<NativePlayer> create() =>
      throw UnsupportedError('Preview playback is not available here');
}
