import 'manifest.dart';

/// Thrown when a project was written by a newer VROQ STUDIO version.
/// Such files are never rewritten by an older build.
class UnsupportedFormatVersion implements Exception {
  const UnsupportedFormatVersion(this.found);
  final int found;

  @override
  String toString() =>
      'Project format v$found is newer than supported v$kCurrentFormatVersion';
}

typedef _Step = Map<String, dynamic> Function(Map<String, dynamic>);

/// Ordered migration steps: index i upgrades version (i + 1) -> (i + 2).
/// Empty while only v1 exists; add a step whenever the format changes.
final List<_Step> _steps = <_Step>[];

/// Brings raw manifest JSON up to [kCurrentFormatVersion].
Map<String, dynamic> migrateManifestJson(Map<String, dynamic> json) {
  final v = json['formatVersion'];
  if (v is! int || v < 1) {
    throw const FormatException('Missing or invalid formatVersion');
  }
  if (v > kCurrentFormatVersion) throw UnsupportedFormatVersion(v);
  var out = Map<String, dynamic>.from(json);
  for (var from = v; from < kCurrentFormatVersion; from++) {
    out = _steps[from - 1](out);
    out['formatVersion'] = from + 1;
  }
  return out;
}
