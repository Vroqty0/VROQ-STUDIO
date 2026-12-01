import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/domain/media_tools.dart';
import 'package:vroq_mobile/platform/tools_bridge.dart';

void main() {
  const s = 1000000;

  test('base names drop the extension and unsafe characters', () {
    expect(toolBaseName('holiday.mp4'), 'holiday');
    expect(toolBaseName('a/b:c?.mov'), 'a_b_c_');
    expect(toolBaseName('.hidden'), 'hidden');
    expect(toolBaseName('archive.tar.gz'), 'archive.tar');
    expect(toolBaseName('   '), 'VROQ');
    expect(toolBaseName('x' * 80).length, 50);
  });

  test('compress request carries size, quality and audio choice', () {
    final r = ToolRequest.compress('content://a', 'clip.mp4',
        size: CompressSize.p480,
        quality: CompressQuality.low,
        removeAudio: true);
    expect(r.toChannel(), {
      'op': 'compress',
      'inputs': ['content://a'],
      'baseName': 'clip',
      'maxShortSide': 480,
      'bitsPerPixel': 0.045,
      'removeAudio': true,
    });
    expect(r.historyPreset, 'tool:compress');
  });

  test('trim validates and clamps the range', () {
    final r = ToolRequest.trim('u', 'a.mp3',
        startUs: s, endUs: 20 * s, durationUs: 10 * s);
    expect(r.params, {'startUs': s, 'endUs': 10 * s});
    expect(() => ToolRequest.trim('u', 'a', startUs: s, endUs: s + 10),
        throwsArgumentError);
    expect(
        () => ToolRequest.trim('u', 'a',
            startUs: 11 * s, endUs: 12 * s, durationUs: 10 * s),
        throwsArgumentError);
    expect(() => ToolRequest.trim('u', 'a', startUs: -1, endUs: s),
        throwsArgumentError);
  });

  test('merge needs 2..50 files and keeps their order', () {
    expect(() => ToolRequest.merge(['a'], 'x'), throwsArgumentError);
    expect(() => ToolRequest.merge(List.filled(51, 'a'), 'x'),
        throwsArgumentError);
    final r = ToolRequest.merge(['b', 'a', 'c'], 'first.mp4');
    expect(r.inputs, ['b', 'a', 'c']);
    expect(r.baseName, 'first');
  });

  test('gif options are clamped', () {
    final r = ToolRequest.gif('u', 'v.mp4',
        startUs: -5, durationUs: 60 * s, size: 5000, fps: 100);
    expect(r.params, {
      'startUs': 0,
      'durationUs': maxGifUs,
      'size': 1080,
      'fps': 30,
    });
  });

  test('frame and audio requests', () {
    expect(ToolRequest.frame('u', 'v.mp4', atUs: 2500000).toChannel(), {
      'op': 'frame',
      'inputs': ['u'],
      'baseName': 'v',
      'atUs': 2500000,
    });
    expect(ToolRequest.audio('u', 'song.flac').toChannel()['op'], 'audio');
  });

  test('tools pick the right files', () {
    expect(MediaTool.gif.mimes, ['video/*']);
    expect(MediaTool.info.mimes, contains('image/*'));
    expect(MediaTool.merge.multiple, isTrue);
    expect(MediaTool.trim.multiple, isFalse);
    expect(MediaTool.info.producesFile, isFalse);
  });

  test('compressed size estimate', () {
    // 1080x1920 → 720x1280, 30 fps, 0.07 bpp ≈ 1.94 Mb/s + 128 kb/s, 10 s.
    final b = estimateCompressedBytes(
      width: 1080,
      height: 1920,
      durationUs: 10 * s,
      size: CompressSize.p720,
      quality: CompressQuality.medium,
    )!;
    expect(b, closeTo((720 * 1280 * 30 * 0.07 + 128000) * 10 / 8, 1));
    expect(
        estimateCompressedBytes(
            width: null,
            height: 10,
            durationUs: s,
            size: CompressSize.original,
            quality: CompressQuality.high),
        isNull);
  });

  test('media details parse channel maps', () {
    final d = MediaDetails.fromMap({
      'kind': 'video',
      'name': 'v.mp4',
      'size': 1234,
      'mime': 'video/mp4',
      'durationUs': 5000000,
      'width': 1920,
      'height': 1080,
      'rotation': 90,
      'tags': {'title': 'Hi', 'bad': 3},
      'streams': [
        {'type': 'video', 'mime': 'video/avc', 'frameRate': 29.97},
        {'type': 'audio', 'mime': 'audio/mp4a-latm', 'channels': 2},
      ],
    });
    expect(d.displayWidth, 1080);
    expect(d.displayHeight, 1920);
    expect(d.tags, {'title': 'Hi'});
    expect(d.frameRate, 29.97);
    expect(d.hasAudio, isTrue);
    expect(d.streams[1].channels, 2);

    final p = PickedMedia.fromMap(
        {'uri': 'content://x', 'name': 'x.mp3', 'size': -1, 'mime': null});
    expect(p.sizeBytes, isNull);
  });
}
