/// Pure-Dart model of the Media Tools screen: what each tool needs and how
/// a run is described to the native side ("vroq/tools", ToolsBridge.kt).
library;

/// The tools on the Media Tools screen.
enum MediaTool {
  /// Technical details of any media file (read only).
  info,

  /// Re-encode a video smaller (H.264 + AAC MP4).
  compress,

  /// Keep one part of a video or audio file.
  trim,

  /// Join several videos (or several audio files) end to end.
  merge,

  /// Sound only, as AAC in an M4A (also converts MP3/WAV/FLAC… to M4A).
  audio,

  /// Animated GIF from a part of a video.
  gif,

  /// One video frame as a JPEG.
  frame;

  /// MIME filters for the system picker.
  List<String> get mimes => switch (this) {
        MediaTool.info => const ['video/*', 'audio/*', 'image/*'],
        MediaTool.compress || MediaTool.gif || MediaTool.frame => const ['video/*'],
        MediaTool.trim || MediaTool.merge || MediaTool.audio => const [
            'video/*',
            'audio/*'
          ],
      };

  bool get multiple => this == MediaTool.merge;

  /// Whether the tool produces a file (everything but [info]).
  bool get producesFile => this != MediaTool.info;
}

/// Compression target: the short side of the output (0 keeps the size).
enum CompressSize {
  p1080(1080),
  p720(720),
  p480(480),
  original(0);

  const CompressSize(this.shortSide);
  final int shortSide;
}

/// Compression strength, as bits per pixel per frame for the encoder.
enum CompressQuality {
  high(0.10),
  medium(0.07),
  low(0.045);

  const CompressQuality(this.bitsPerPixel);
  final double bitsPerPixel;
}

/// Longest GIF the tool makes (keeps files and memory reasonable).
const int maxGifUs = 15000000;

/// Shortest trim the tool accepts.
const int minTrimUs = 100000;

/// One tool run, ready for the channel.
class ToolRequest {
  const ToolRequest._(this.tool, this.inputs, this.baseName, this.params);

  final MediaTool tool;

  /// content:// URIs from the picker.
  final List<String> inputs;

  /// Output name without extension (the native side adds a suffix).
  final String baseName;
  final Map<String, Object?> params;

  factory ToolRequest.compress(
    String uri,
    String fileName, {
    CompressSize size = CompressSize.p720,
    CompressQuality quality = CompressQuality.medium,
    bool removeAudio = false,
  }) =>
      ToolRequest._(MediaTool.compress, [uri], toolBaseName(fileName), {
        'maxShortSide': size.shortSide,
        'bitsPerPixel': quality.bitsPerPixel,
        'removeAudio': removeAudio,
      });

  /// Keeps [startUs, endUs) of the file; [durationUs] is the file length
  /// (when known) to validate the range.
  factory ToolRequest.trim(
    String uri,
    String fileName, {
    required int startUs,
    required int endUs,
    int? durationUs,
  }) {
    if (startUs < 0 || endUs - startUs < minTrimUs) {
      throw ArgumentError('Trim range too short');
    }
    if (durationUs != null && durationUs > 0 && startUs >= durationUs) {
      throw ArgumentError('Trim starts after the end');
    }
    final end = durationUs != null && durationUs > 0 && endUs > durationUs
        ? durationUs
        : endUs;
    return ToolRequest._(MediaTool.trim, [uri], toolBaseName(fileName),
        {'startUs': startUs, 'endUs': end});
  }

  factory ToolRequest.merge(List<String> uris, String firstFileName) {
    if (uris.length < 2) throw ArgumentError('Merge needs at least two files');
    if (uris.length > 50) throw ArgumentError('Merge takes at most 50 files');
    return ToolRequest._(
        MediaTool.merge, List.unmodifiable(uris), toolBaseName(firstFileName), const {});
  }

  factory ToolRequest.audio(String uri, String fileName) =>
      ToolRequest._(MediaTool.audio, [uri], toolBaseName(fileName), const {});

  /// GIF of [durationUs] (clamped to [maxGifUs]) from [startUs].
  factory ToolRequest.gif(
    String uri,
    String fileName, {
    required int startUs,
    required int durationUs,
    int size = 480,
    int fps = 10,
  }) =>
      ToolRequest._(MediaTool.gif, [uri], toolBaseName(fileName), {
        'startUs': startUs < 0 ? 0 : startUs,
        'durationUs': durationUs.clamp(minTrimUs, maxGifUs),
        'size': size.clamp(64, 1080),
        'fps': fps.clamp(2, 30),
      });

  factory ToolRequest.frame(String uri, String fileName, {required int atUs}) =>
      ToolRequest._(MediaTool.frame, [uri], toolBaseName(fileName),
          {'atUs': atUs < 0 ? 0 : atUs});

  Map<String, Object?> toChannel() => {
        'op': tool.name,
        'inputs': inputs,
        'baseName': baseName,
        ...params,
      };

  /// Short label for the export history, e.g. `tool:gif`.
  String get historyPreset => 'tool:${tool.name}';
}

/// Output base name from a picked file name: extension dropped, no path
/// or control characters, at most 50 characters, never empty.
String toolBaseName(String fileName) {
  var n = fileName.trim();
  final dot = n.lastIndexOf('.');
  if (dot > 0) n = n.substring(0, dot);
  n = n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  while (n.startsWith('.')) {
    n = n.substring(1);
  }
  if (n.length > 50) n = n.substring(0, 50).trim();
  return n.isEmpty ? 'VROQ' : n;
}

/// Estimated output size in bytes for compression (video only, audio
/// adds ~128 kb/s), or null when the size is unknown.
int? estimateCompressedBytes({
  required int? width,
  required int? height,
  required int? durationUs,
  double fps = 30,
  required CompressSize size,
  required CompressQuality quality,
  bool withAudio = true,
}) {
  if (width == null || height == null || durationUs == null) return null;
  if (width <= 0 || height <= 0 || durationUs <= 0) return null;
  var w = width.toDouble();
  var h = height.toDouble();
  final short = w < h ? w : h;
  if (size.shortSide > 0 && short > size.shortSide) {
    final k = size.shortSide / short;
    w *= k;
    h *= k;
  }
  var videoBps = w * h * fps * quality.bitsPerPixel;
  videoBps = videoBps.clamp(300000, 50000000).toDouble();
  final bps = videoBps + (withAudio ? 128000 : 0);
  return (bps * durationUs / 1e6 / 8).round();
}
