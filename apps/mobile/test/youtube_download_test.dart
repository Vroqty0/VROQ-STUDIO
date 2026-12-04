import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/domain/youtube_download.dart';

void main() {
  const id = 'dQw4w9WgXcQ';
  const canonical = 'https://www.youtube.com/watch?v=$id';

  test('links of every common shape resolve to the watch URL', () {
    for (final link in [
      'https://www.youtube.com/watch?v=$id',
      'https://youtube.com/watch?v=$id&t=42s&list=PL123',
      'http://m.youtube.com/watch?feature=share&v=$id',
      'https://music.youtube.com/watch?v=$id&si=abc',
      'https://youtu.be/$id',
      'https://youtu.be/$id?si=Xyz123',
      'youtu.be/$id',
      'www.youtube.com/watch?v=$id',
      'https://www.youtube.com/shorts/$id',
      'https://youtube.com/shorts/$id?feature=share',
      'https://www.youtube.com/live/$id',
      'https://www.youtube.com/embed/$id',
      'https://www.youtube-nocookie.com/embed/$id',
      'Check this out! https://youtu.be/$id via the YouTube app',
      '  https://WWW.YOUTUBE.COM/watch?v=$id  ',
    ]) {
      expect(normalizeYoutubeUrl(link), canonical, reason: link);
    }
  });

  test('other links and text are rejected', () {
    for (final link in [
      '',
      'hello',
      id,
      'https://www.youtube.com/',
      'https://www.youtube.com/@SomeChannel',
      'https://www.youtube.com/playlist?list=PL123',
      'https://www.youtube.com/watch?v=short',
      'https://www.youtube.com/watch?v=${id}x',
      'https://youtu.be/',
      'https://vimeo.com/123456',
      'https://notyoutube.com.evil.example/watch?v=$id',
    ]) {
      expect(normalizeYoutubeUrl(link), isNull, reason: link);
    }
  });

  test('base names are file safe and short', () {
    expect(youtubeBaseName('Ep. 3: "Live" at <Home>?'), 'Ep. 3_ _Live_ at _Home__');
    expect(youtubeBaseName('a/b\\c|d'), 'a_b_c_d');
    expect(youtubeBaseName('  many   spaces  '), 'many spaces');
    expect(youtubeBaseName('...hidden'), 'hidden');
    expect(youtubeBaseName('   '), 'YouTube');
    expect(youtubeBaseName('x' * 100).length, 60);
  });

  YoutubeVideo sample() => YoutubeVideo.fromMap({
        'title': '  Song  ',
        'uploader': 'Artist',
        'durationS': 213,
        'thumbnail': 'https://i.ytimg.com/vi/$id/hq.jpg',
        'formats': [
          {'id': 'v720-136', 'kind': 'video', 'height': 720, 'fps': 30, 'sizeBytes': 20000000},
          {'id': 'v1080-299', 'kind': 'video', 'height': 1080, 'fps': 60, 'sizeBytes': -1},
          {'id': 'v1440-264', 'kind': 'video', 'height': 1440, 'fps': 30},
          {'id': 'p360-18', 'kind': 'video', 'height': 360, 'fps': 30},
          {'id': 'a-140', 'kind': 'audio', 'bitrate': 129000, 'sizeBytes': 3400000},
          {'kind': 'video'}, // no id: ignored
          'junk',
        ],
      });

  test('resolved videos parse and sort their formats', () {
    final v = sample();
    expect(v.title, 'Song');
    expect(v.uploader, 'Artist');
    expect(v.durationS, 213);
    expect(v.formats, hasLength(5));
    expect(v.videoFormats.map((f) => f.label),
        ['1440p', '1080p60', '720p', '360p']);
    expect(v.audioFormat!.id, 'a-140');
    expect(v.audioFormat!.label, '129 kb/s');
    expect(v.audioFormat!.extension, 'm4a');
    expect(v.videoFormats.first.extension, 'mp4');
    expect(v.formats.firstWhere((f) => f.id == 'v1080-299').sizeBytes, isNull);
    expect(v.formats.firstWhere((f) => f.id == 'v720-136').sizeBytes, 20000000);
  });

  test('default video is the best at or below 1080p', () {
    final v = sample();
    expect(v.defaultVideo()!.id, 'v1080-299');
    expect(v.defaultVideo(maxHeight: 720)!.id, 'v720-136');
    expect(v.defaultVideo(maxHeight: 240)!.id, 'p360-18');

    final audioOnly = YoutubeVideo.fromMap({
      'title': '',
      'formats': [
        {'id': 'a-140', 'kind': 'audio'},
      ],
    });
    expect(audioOnly.title, 'YouTube');
    expect(audioOnly.uploader, isNull);
    expect(audioOnly.defaultVideo(), isNull);
    expect(audioOnly.audioFormat!.label, 'M4A');
  });
}
