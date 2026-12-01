import 'package:project_format/project_format.dart';

/// Pure, testable edits on a [ProjectManifest]. The editor screen calls
/// these and keeps the result as its unsaved draft.

/// Stills are placed for 3 seconds; trimming changes that afterwards.
const int kDefaultImageDurationUs = 3000000;

/// Shortest clip a trim or split may leave (0.1 s).
const int kMinClipDurationUs = 100000;

/// Longest a still may be stretched to (10 minutes).
const int kMaxImageDurationUs = 600000000;

enum TimelineOpError { noTrack, trackLocked, noDuration, noClip, splitOutside }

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

Clip _withTiming(Clip c, {String? id, int? startUs, int? sourceInUs, int? durationUs}) =>
    Clip(
      id: id ?? c.id,
      assetId: c.assetId,
      startUs: startUs ?? c.startUs,
      sourceInUs: sourceInUs ?? c.sourceInUs,
      durationUs: durationUs ?? c.durationUs,
    );

List<Clip> _sorted(Iterable<Clip> clips) =>
    [...clips]..sort((a, b) => a.startUs.compareTo(b.startUs));

AssetRef? _assetOf(ProjectManifest m, String assetId) {
  for (final a in m.assets) {
    if (a.id == assetId) return a;
  }
  return null;
}

/// Finds an editable track and one of its clips, or throws.
(int, Track, Clip) _editable(ProjectManifest m, String trackId, String clipId) {
  final index = m.tracks.indexWhere((t) => t.id == trackId);
  if (index < 0) throw const TimelineOpException(TimelineOpError.noTrack);
  final track = m.tracks[index];
  if (track.locked) {
    throw const TimelineOpException(TimelineOpError.trackLocked);
  }
  final clip = track.clips.where((c) => c.id == clipId).firstOrNull;
  if (clip == null) throw const TimelineOpException(TimelineOpError.noClip);
  return (index, track, clip);
}

ProjectManifest _replaceTrack(ProjectManifest m, int index, Track t) {
  final tracks = [...m.tracks];
  tracks[index] = t;
  return m.copyWith(tracks: tracks);
}

/// Clip of [t] under [timelineUs] (start inclusive, end exclusive).
Clip? clipAt(Track t, int timelineUs) {
  for (final c in t.clips) {
    if (c.startUs <= timelineUs && timelineUs < c.endUs) return c;
  }
  return null;
}

/// Rounds [us] to the nearest frame boundary of [fpsNum]/[fpsDen].
int snapToFrame(int us, int fpsNum, int fpsDen) {
  if (fpsNum <= 0 || fpsDen <= 0) return us;
  final den = fpsDen * 1000000;
  final sign = us < 0 ? -1 : 1;
  final frames = (us.abs() * fpsNum + den ~/ 2) ~/ den;
  return sign * ((frames * den + fpsNum ~/ 2) ~/ fpsNum);
}

/// Which edge of a clip a trim moves.
enum TrimEdge { start, end }

/// Limits a trim of [c] by [deltaUs] (positive = towards later time) so the
/// clip stays at least [kMinClipDurationUs] long and inside its source.
/// Stills have no source time and can be stretched up to
/// [kMaxImageDurationUs]; media of unknown length cannot be extended.
int clampTrimDelta(Clip c, AssetRef? asset, TrimEdge edge, int deltaUs) {
  final still = asset?.kind == AssetKind.image;
  final sourceUs = asset?.media?.durationUs;
  final d = c.durationUs;
  int lo;
  int hi;
  switch (edge) {
    case TrimEdge.start:
      // New duration d - delta; new source in (media only) in + delta.
      hi = d - kMinClipDurationUs;
      lo = still ? d - kMaxImageDurationUs : -c.sourceInUs;
    case TrimEdge.end:
      // New duration d + delta.
      lo = kMinClipDurationUs - d;
      if (still) {
        hi = kMaxImageDurationUs - d;
      } else if (sourceUs != null && sourceUs > 0) {
        hi = sourceUs - c.sourceInUs - d;
      } else {
        hi = 0;
      }
  }
  if (lo > hi) return 0;
  return deltaUs.clamp(lo, hi);
}

/// Ripple trim: moves one edge of a clip by [deltaUs] (clamped with
/// [clampTrimDelta]). The clip keeps its start on the timeline; clips after
/// it move by the change in length, so no gap or overlap appears.
ProjectManifest trimClip(
  ProjectManifest m,
  String trackId,
  String clipId,
  TrimEdge edge,
  int deltaUs,
) {
  final (index, track, clip) = _editable(m, trackId, clipId);
  final asset = _assetOf(m, clip.assetId);
  final delta = clampTrimDelta(clip, asset, edge, deltaUs);
  if (delta == 0) return m;
  final still = asset?.kind == AssetKind.image;
  final Clip trimmed = switch (edge) {
    TrimEdge.start => _withTiming(
        clip,
        sourceInUs: still ? clip.sourceInUs : clip.sourceInUs + delta,
        durationUs: clip.durationUs - delta,
      ),
    TrimEdge.end => _withTiming(clip, durationUs: clip.durationUs + delta),
  };
  final shift = trimmed.durationUs - clip.durationUs;
  final clips = [
    for (final c in _sorted(track.clips))
      if (c.id == clip.id)
        trimmed
      else if (c.startUs >= clip.endUs)
        _withTiming(c, startUs: c.startUs + shift)
      else
        c,
  ];
  return _replaceTrack(m, index, track.copyWith(clips: clips));
}

/// Cuts a clip in two at [atUs] (timeline time). The right part gets
/// [newClipId]. Both parts must be at least [kMinClipDurationUs] long.
ProjectManifest splitClip(
  ProjectManifest m,
  String trackId,
  String clipId,
  int atUs, {
  required String newClipId,
}) {
  final (index, track, clip) = _editable(m, trackId, clipId);
  if (atUs - clip.startUs < kMinClipDurationUs ||
      clip.endUs - atUs < kMinClipDurationUs) {
    throw const TimelineOpException(TimelineOpError.splitOutside);
  }
  final still = _assetOf(m, clip.assetId)?.kind == AssetKind.image;
  final leftUs = atUs - clip.startUs;
  final left = _withTiming(clip, durationUs: leftUs);
  final right = _withTiming(
    clip,
    id: newClipId,
    startUs: atUs,
    sourceInUs: still ? clip.sourceInUs : clip.sourceInUs + leftUs,
    durationUs: clip.durationUs - leftUs,
  );
  final clips = [
    for (final c in _sorted(track.clips))
      if (c.id == clip.id) ...[left, right] else c,
  ];
  return _replaceTrack(m, index, track.copyWith(clips: clips));
}

/// Swaps a clip with its previous ([step] < 0) or next ([step] > 0)
/// neighbour. The pair keeps its span: the earlier one starts where the
/// first started and the later one ends where the second ended, so any gap
/// between them stays. Returns [m] unchanged at either end of the track.
ProjectManifest moveClip(
  ProjectManifest m,
  String trackId,
  String clipId,
  int step,
) {
  final (index, track, clip) = _editable(m, trackId, clipId);
  final clips = _sorted(track.clips);
  final i = clips.indexWhere((c) => c.id == clip.id);
  final j = step < 0 ? i - 1 : i + 1;
  if (step == 0 || j < 0 || j >= clips.length) return m;
  final first = clips[i < j ? i : j];
  final second = clips[i < j ? j : i];
  final spanStart = first.startUs;
  final spanEnd = second.endUs;
  final newFirst = _withTiming(second, startUs: spanStart);
  final newSecondStart = spanEnd - first.durationUs;
  final newSecond = _withTiming(first,
      startUs: newSecondStart < newFirst.endUs ? newFirst.endUs : newSecondStart);
  final lo = i < j ? i : j;
  clips[lo] = newFirst;
  clips[lo + 1] = newSecond;
  return _replaceTrack(m, index, track.copyWith(clips: clips));
}
