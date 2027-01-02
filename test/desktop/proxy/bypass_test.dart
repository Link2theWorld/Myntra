import 'package:fl_clash/desktop/proxy/bypass.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the usual list covers the private networks and nothing else', () {
    final list = usualBypass(isWindows: false);
    expect(list, hasLength(21));
    expect(list.where((entry) => entry.startsWith('172.')), [
      for (int part = 16; part <= 31; part++) '172.$part.*',
    ]);
    expect(usualBypass(isWindows: true), [...list, '<local>']);
  });

  test('the mistake of an older version is taken out of a stored list', () {
    expect(corrected(['a', ' 172.2* ', '172.30.*']), [
      'a',
      for (int part = 20; part <= 29; part++) '172.$part.*',
      '172.30.*',
    ]);
    final usual = usualBypass(isWindows: true);
    expect(corrected(usual), usual);
  });
}
