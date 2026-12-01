import 'dart:math';

final Random _rng = Random.secure();
final RegExp _idPattern = RegExp(r'^[a-f0-9]{32}$');

/// 128-bit random id, lowercase hex. Used for projects, tracks, clips, assets.
String generateId() {
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

/// Ids are used to build file-system paths, so anything that is not exactly
/// 32 lowercase hex characters is rejected (prevents path traversal).
bool isValidId(String id) => _idPattern.hasMatch(id);
