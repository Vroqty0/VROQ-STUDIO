import 'package:flutter_test/flutter_test.dart';
import 'package:vroq_mobile/core/format.dart';
import 'package:vroq_mobile/l10n/strings.dart';

void main() {
  test('Turkish and English string tables have the same keys', () {
    final en = S.tables['en']!.keys.toSet();
    final tr = S.tables['tr']!.keys.toSet();
    expect(tr.difference(en), isEmpty, reason: 'keys only in tr');
    expect(en.difference(tr), isEmpty, reason: 'keys only in en');
  });

  test('placeholders are substituted', () {
    const s = S(AppLanguage.en);
    expect(s.t('create.defaultName', {'n': '3'}), 'Project 3');
    expect(s.t('missing.key'), 'missing.key');
  });

  test('language codes', () {
    expect(AppLanguage.fromCode('en'), AppLanguage.en);
    expect(AppLanguage.fromCode('xx'), AppLanguage.tr);
  });

  test('byte formatting', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });
}
