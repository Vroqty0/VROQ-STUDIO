import 'package:project_format/project_format.dart';

/// Pure, testable edits on a [ProjectManifest]. The editor screen calls
/// these and keeps the result as its unsaved draft.

/// Stills are placed for 3 seconds until trimming arrives (Phase 3).
const int kDefaultImageDurationUs = 3000000;

enum TimelineOpError { noTrack, trackLocked, noDuration }

class TimelineOpException implements Exception {
  const TimelineOpException(this.error);
  final TimelineOpError error;

  @override
  String toString() => 'TimelineOpException(${error.name})';
}

const Map<String, String> _extByMime = {
  'video/mp4': 'mp4',
  'video/quicktime': 'mov',
  'video/x-matroska': 'mkv',
  'video/webm': 'webm',
  'video/3gpp': '3gp',
  'audio/mpeg': 'mp3',
  'audio/mp4': 'm4a',
  'audio/aac': 'aac',
  'audio/wav': 'wav',
  'audio/x-wav': 'wav',
  'audio/flac': 'flac',
  'audio/ogg': 'ogg',
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/heic': 'heic',
  'image/gif': 'gif',
};

/// File extension for an imported copy: from the original name when it has
/// a plausible one, otherwise from the MIME type, otherwise `bin`.
String extensionFor(String name, String? mimeType) {
  final dot = name.lastIndexOf('.');
  if (dot > 0 && dot < name.length - 1) {
    final ext = name.substring(dot + 1).toLowerCase();
    if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) return ext;
  }
  return _extByMime[mimeType?.toLowerCase()] ?? 'bin';
}

/// Which track kind an asset is placed on.
TrackKind? trackKindFor(AssetKind kind) => switch (kind) {
      AssetKind.video || AssetKind.image => TrackKind.video,
      AssetKind.audio => TrackKind.audio,
      _ => null,
    };

/// Length of a new clip made from [a], or null if it cannot be placed.
int? clipDurationFor(AssetRef a) {
  if (a.kind == AssetKind.image) return kDefaultImageDurationUs;
  final d = a.media?.durationUs;
  return d != null && d > 0 ? d : null;
}

/// Appends [a] to the end of the first unlocked track of the right kind.
ProjectManifest appendClip(
  ProjectManifest m,
  AssetRef a, {
  required String clipId,
}) {
  final kind = trackKindFor(a.kind);
  final duration = clipDurationFor(a);
  if (kind == null) throw const TimelineOpException(TimelineOpError.noTrack);
  if (duration == null) {
    throw const TimelineOpException(TimelineOpError.noDuration);
  }
  final candidates = [
    for (var i = 0; i < m.tracks.length; i++)
      if (m.tracks[i].kind == kind) i,
  ];
  if (candidates.isEmpty) {
    throw const TimelineOpException(TimelineOpError.noTrack);
  }
  final index = candidates.firstWhere(
    (i) => !m.tracks[i].locked,
    orElse: () => throw const TimelineOpException(TimelineOpError.trackLocked),
  );
  final track = m.tracks[index];
  final clip = Clip(
    id: clipId,
    assetId: a.id,
    startUs: track.endUs,
    sourceInUs: 0,
    durationUs: duration,
  );
  final tracks = [...m.tracks];
  tracks[index] = track.copyWith(clips: [...track.clips, clip]);
  return m.copyWith(tracks: tracks);
}

/// Removes clips matching [remove] from [t] and closes the gaps (ripple).
Track _rippleRemove(Track t, bool Function(Clip) remove) {
  final sorted = [...t.clips]..sort((a, b) => a.startUs.compareTo(b.startUs));
  final out = <Clip>[];
  var shift = 0;
  for (final c in sorted) {
    if (remove(c)) {
      shift += c.durationUs;
      continue;
    }
    out.add(shift == 0
        ? c
        : Clip(
            id: c.id,
            assetId: c.assetId,
            startUs: c.startUs - shift < 0 ? 0 : c.startUs - shift,
            sourceInUs: c.sourceInUs,
            durationUs: c.durationUs,
          ));
  }
  return t.copyWith(clips: out);
}

/// Ripple-deletes one clip. Locked tracks are not changed.
ProjectManifest removeClip(ProjectManifest m, String trackId, String clipId) {
  return m.copyWith(tracks: [
    for (final t in m.tracks)
      if (t.id == trackId && !t.locked)
        _rippleRemove(t, (c) => c.id == clipId)
      else
        t,
  ]);
}

/// Number of clips on any track that use [assetId].
int clipsUsing(ProjectManifest m, String assetId) => m.tracks.fold(
    0, (n, t) => n + t.clips.where((c) => c.assetId == assetId).length);

/// Removes an asset and every clip using it (also on locked tracks, because
/// a clip without its asset would make the manifest invalid).
ProjectManifest withoutAsset(ProjectManifest m, String assetId) {
  return m.copyWith(
    assets: m.assets.where((a) => a.id != assetId).toList(),
    tracks: [
      for (final t in m.tracks) _rippleRemove(t, (c) => c.assetId == assetId),
    ],
  );
}

/// True when two track lists differ in flags or clips.
bool tracksDiffer(List<Track> a, List<Track> b) {
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.id != y.id ||
        x.locked != y.locked ||
        x.hidden != y.hidden ||
        x.muted != y.muted ||
        x.clips.length != y.clips.length) {
      return true;
    }
    for (var j = 0; j < x.clips.length; j++) {
      final c = x.clips[j];
      final d = y.clips[j];
      if (c.id != d.id ||
          c.startUs != d.startUs ||
          c.durationUs != d.durationUs ||
          c.sourceInUs != d.sourceInUs) {
        return true;
      }
    }
  }
  return false;
}
