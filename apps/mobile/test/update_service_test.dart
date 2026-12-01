import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/core/build_info.dart';
import 'package:vroq_mobile/domain/update_service.dart';

Map<String, Object?> release({
  String tag = 'build-42',
  String host = 'github.com',
  int size = 1000,
  bool withSha = true,
}) =>
    {
      'tag_name': tag,
      'name': 'VROQ STUDIO 0.1.42',
      'body': 'notes',
      'assets': [
        {
          'name': 'vroq-studio.apk',
          'size': size,
          'browser_download_url': 'https://$host/o/r/releases/download/$tag/vroq-studio.apk',
        },
        if (withSha)
          {
            'name': 'vroq-studio.apk.sha256',
            'size': 65,
            'browser_download_url': 'https://$host/o/r/releases/download/$tag/vroq-studio.apk.sha256',
          },
      ],
    };

void main() {
  test('valid release is parsed', () {
    final u = UpdateService.parseRelease(release())!;
    expect(u.buildNumber, 42);
    expect(u.apkSize, 1000);
    expect(u.apkUrl.host, 'github.com');
  });

  test('untrusted host, bad tag, missing checksum, bad size are rejected', () {
    expect(UpdateService.parseRelease(release(host: 'evil.example')), isNull);
    expect(UpdateService.parseRelease(release(tag: 'v1.0')), isNull);
    expect(UpdateService.parseRelease(release(withSha: false)), isNull);
    expect(UpdateService.parseRelease(release(size: 0)), isNull);
    expect(UpdateService.parseRelease('not a map'), isNull);
  });

  test('local builds have updates disabled', () {
    expect(BuildInfo.buildNumber, 0);
    expect(BuildInfo.updatesEnabled, isFalse);
  });
}
