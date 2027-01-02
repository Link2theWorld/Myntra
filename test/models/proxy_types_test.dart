import 'package:fl_clash/features/editor/clash_schema.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final proxy = clashConfigSchema.fields['proxies']!.entry!;

  test('no type list offers easytier or zerotier, and tailscale stays', () {
    for (final types in [proxy.fields['type']!.values, proxy.variants.keys]) {
      expect(types, contains('tailscale'));
      expect(types, isNot(contains('easytier')));
      expect(types, isNot(contains('zerotier')));
    }
  });

  test('hysteria offers no faketcp protocol', () {
    expect(proxy.variants['hysteria']!['protocol']!.values, [
      'udp',
      'wechat-video',
    ]);
  });
}
