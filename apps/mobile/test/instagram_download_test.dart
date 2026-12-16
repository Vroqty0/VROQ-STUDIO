import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/domain/instagram_download.dart';
import 'package:vroq_mobile/domain/youtube_download.dart';
import 'package:vroq_mobile/l10n/strings.dart';

void main() {
  const code = 'aye83DjauH';
  const id = '482584233761418119';
  const post = 'https://www.instagram.com/p/$code/';
  const cdn = 'https://scontent.cdninstagram.com/v';

  Map<String, Object?> reel({String name = 'a', bool audio = true}) => {
        'pk': id,
        'media_type': 2,
        'has_audio': audio,
        'video_duration': 8.7,
        'user': {'username': 'naomi'},
        'caption': {'text': '\n Gün batımı 🌅\nikinci satır'},
        'image_versions2': {
          'candidates': [
            {'url': '$cdn/big.jpg', 'width': 1080},
            {'url': '$cdn/mid.jpg', 'width': 480},
            {'url': '$cdn/tiny.jpg', 'width': 150},
          ],
        },
        'video_versions': [
          {'url': '$cdn/$name-480.mp4', 'width': 480, 'height': 854},
          {'url': '$cdn/$name-720.mp4', 'width': 720, 'height': 1280},
          {'url': '$cdn/$name-720b.mp4', 'width': 720, 'height': 1280},
          {'url': 'https://evil.example/x.mp4', 'width': 2160, 'height': 3840},
        ],
      };

  String page(Object? media) => jsonEncode({
        'require': [
          [
            'RelayPrefetchedStreamCache',
            {
              'data': {
                'xig_polaris_media': {'if_not_gated_logged_out': media},
              },
            },
          ],
        ],
      });

  test('post links of every common shape open the post page', () {
    for (final link in [
      post,
      'https://instagram.com/p/$code/?foo=bar#abc',
      'https://www.instagram.com/reel/$code/?igsh=MzRlODBiNWFlZA==',
      'https://www.instagram.com/reels/$code',
      'https://www.instagram.com/tv/$code/',
      'https://www.instagram.com/some.user/reel/$code/',
      'instagram.com/reel/$code',
      'instagr.am/p/$code',
      'Şuna bak https://www.instagram.com/reel/$code/ çok iyi',
    ]) {
      expect(normalizeInstagramUrl(link), post, reason: link);
    }
    expect(normalizeInstagramUrl('https://www.instagram.com/share/reel/BAxyz12'),
        'https://www.instagram.com/share/reel/BAxyz12/');
    expect(
        instagramShortcode(
            'https://www.instagram.com/accounts/login/?next=%2Freel%2F$code%2F'),
        code);
  });

  test('other links are rejected', () {
    for (final link in [
      '',
      'hello',
      code,
      'https://www.instagram.com/',
      'https://www.instagram.com/some.user/',
      'https://www.instagram.com/stories/some.user/3456789012345/',
      'https://www.instagram.com/reels/audio/1234567890/',
      'https://www.instagram.com.evil.example/p/$code/',
      'https://evil-instagram.com/p/$code/',
      'https://evil.example/instagram.com/p/$code/',
      'https://youtu.be/dQw4w9WgXcQ',
    ]) {
      expect(normalizeInstagramUrl(link), isNull, reason: link);
    }
  });

  test('media ids and media servers', () {
    expect(instagramMediaId(code), id);
    expect(instagramMediaId('$code${'A' * 28}'), id);
    expect(isInstagramMediaUrl('$cdn/a.mp4'), isTrue);
    expect(isInstagramMediaUrl('https://x.fna.fbcdn.net/a.mp4'), isTrue);
    expect(isInstagramMediaUrl('http://x.fbcdn.net/a.mp4'), isFalse);
    expect(isInstagramMediaUrl('https://fbcdn.net.evil.example/a'), isFalse);
  });

  test('a reel gives its sizes, sound, title and thumbnail', () {
    final v = parseInstagramPost([page(reel())], code)!.single;
    expect(v.title, 'Gün batımı 🌅');
    expect(v.uploader, '@naomi');
    expect(v.durationS, 9);
    expect(v.thumbnail, '$cdn/mid.jpg');
    expect(v.videoFormats.map((f) => f.label), ['720p', '480p']);
    expect(v.defaultVideo()!.url, '$cdn/a-720.mp4');
    expect(v.audioFormat!.url, '$cdn/a-720.mp4');
    expect(v.audioFormat!.extension, 'm4a');

    final silent = parseInstagramPost([page(reel(audio: false))], code)!;
    expect(silent.single.audioFormat, isNull);
  });

  test('other posts on the page are not mistaken for the linked one', () {
    final other = {...reel(name: 'other'), 'pk': '999'};
    final mixed = jsonEncode({
      'more': [other],
      'post': reel(),
    });
    expect(parseInstagramPost([mixed], code)!.single.defaultVideo()!.url,
        '$cdn/a-720.mp4');
    expect(parseInstagramPost([jsonEncode({'more': [other]})], code), isNull);
    // Without a known code only the page's own post counts.
    expect(parseInstagramPost([page(other)], null), hasLength(1));
  });

  test('carousels keep their videos, photo posts have none', () {
    final photo = {
      'media_type': 1,
      'image_versions2': {'candidates': <Object>[]},
    };
    final carousel = {
      'pk': id,
      'user': {'username': 'naomi'},
      'carousel_media': [
        {...reel(name: 'one'), 'pk': '1'},
        photo,
        {...reel(name: 'two'), 'pk': '2'},
      ],
    };
    final v = parseInstagramPost([page(carousel)], code)!;
    expect(v.map((e) => e.defaultVideo()!.url),
        ['$cdn/one-720.mp4', '$cdn/two-720.mp4']);
    expect(v.first.title, '@naomi');
    expect(parseInstagramPost([page({...photo, 'pk': id})], code), isEmpty);
    // A video without an address is "not found", not "no video".
    expect(
        parseInstagramPost([
          page({'pk': id, 'media_type': 2, 'video_versions': <Object>[]}),
        ], code),
        isNull);
  });

  String embed(Object media) {
    final context = jsonEncode({
      'context': {'media': media},
    });
    return 's.handle({"x":[{"contextJSON":${jsonEncode(context)}}]});';
  }

  final web = {
    'shortcode': code,
    'is_video': true,
    'video_url': '$cdn/web.mp4',
    'dimensions': {'width': 640, 'height': 640},
    'owner': {'username': 'naomi'},
  };

  test('falls back to the embed page', () async {
    final opened = <String>[];
    Future<InstagramPage> read(String url) async {
      opened.add(url);
      return url.contains('/embed/')
          ? InstagramPage(url: url, scripts: [embed(web)])
          : const InstagramPage(
              url: 'https://www.instagram.com/accounts/login/',
              problem: 'login');
    }

    final v = (await resolveInstagram(post, read)).single;
    expect(opened, [post, '${post}embed/captioned/']);
    expect(v.defaultVideo()!.label, '640p');
    expect(v.defaultVideo()!.url, '$cdn/web.mp4');
  });

  test('share links use the address they lead to', () async {
    final v = await resolveInstagram(
      'https://www.instagram.com/share/BAxyz12/',
      (_) async => InstagramPage(url: post, scripts: [page(reel())]),
    );
    expect(v, hasLength(1));
  });

  test('embed player address is the last resort', () async {
    final v = await resolveInstagram(
      post,
      (url) async => InstagramPage(
          url: url, videos: ['https://evil.example/a.mp4', '$cdn/p.mp4']),
    );
    expect(v.single.defaultVideo()!.url, '$cdn/p.mp4');
    expect(v.single.defaultVideo()!.label, 'MP4');
  });

  test('every failure has its own code and text', () async {
    Future<String> codeOf(InstagramPage Function(String url) read) async {
      try {
        await resolveInstagram(post, (u) async => read(u));
      } on InstagramException catch (e) {
        return e.code;
      }
      return 'none';
    }

    final codes = [
      await codeOf((u) => InstagramPage(url: u, problem: 'login')),
      await codeOf((u) => InstagramPage(url: u, problem: 'blocked')),
      await codeOf((u) => InstagramPage(url: u, problem: 'unavailable')),
      await codeOf((u) => InstagramPage(url: u)),
      await codeOf((u) => InstagramPage(url: u, scripts: [
            page({'pk': id, 'image_versions2': <String, Object>{}}),
          ])),
    ];
    expect(codes, ['login', 'blocked', 'unavailable', 'empty', 'no_stream']);
    for (final c in codes) {
      expect(S.tables['tr']!.containsKey('ig.err.$c'), isTrue, reason: c);
    }
  });

  test('long captions are not cut inside an emoji', () {
    final name = youtubeBaseName('${'x' * 59}🌅 son');
    expect(name, 'x' * 59);
    expect(youtubeBaseName('', fallback: 'Instagram'), 'Instagram');
  });
}
