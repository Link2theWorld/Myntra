import 'package:fl_clash/desktop/tray/speed.dart';
import 'package:fl_clash/desktop/tray/status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const connected = TrayStatus(isConnected: true);

  test('a thousand of one unit is one of the next', () {
    const kilo = 1024;
    const mega = 1024 * kilo;
    const giga = 1024 * mega;
    for (final (bytes, text) in const [
      (0, '0 B/s'),
      (999, '999 B/s'),
      (1000, '1.0 KB/s'),
      (1023, '1.0 KB/s'),
      (12 * kilo + 300, '12.3 KB/s'),
      (100 * kilo - 1, '100 KB/s'),
      (512 * kilo, '512 KB/s'),
      (999 * kilo, '999 KB/s'),
      (999 * kilo + 600, '1.0 MB/s'),
      (1023 * kilo, '1.0 MB/s'),
      (88 * mega, '88.0 MB/s'),
      (1000 * mega, '1.0 GB/s'),
      (1000 * giga, '1.0 TB/s'),
    ]) {
      expect(traySpeedText(bytes), text);
    }
  });

  test('no number has a form that the Mac makes no room for', () {
    final form = RegExp(r'^(\d{1,3} B/s|(\d{1,2}\.\d|\d{3}) [KMGT]B/s)$');
    for (int bytes = 1; bytes < 900 << 40; bytes = bytes * 21 ~/ 20 + 1) {
      expect(traySpeedText(bytes), matches(form), reason: '$bytes');
    }
  });

  test('it is shown in the menu bar, while connected, when wanted', () {
    const speed = (up: '1.0 KB/s', down: '2.0 KB/s');
    for (final system in TraySystem.values) {
      for (final status in const [TrayStatus(), connected]) {
        for (final isWanted in [true, false]) {
          final isShown =
              system == TraySystem.macOS && isWanted && status == connected;
          expect(
            traySpeed(status, system, isWanted: isWanted, up: 1024, down: 2048),
            isShown ? speed : null,
          );
        }
      }
    }
  });

  test('behind a hidden window nothing is fetched that nobody sees', () {
    TrafficNeed need(
      TrayStatus status, {
      TraySystem system = TraySystem.macOS,
      bool isWindowVisible = false,
      bool isSpeedWanted = true,
    }) => trafficNeed(
      status,
      system,
      isWindowVisible: isWindowVisible,
      isSpeedWanted: isSpeedWanted,
    );
    expect(need(connected, isWindowVisible: true), TrafficNeed.everything);
    expect(need(connected), TrafficNeed.speed);
    expect(need(connected, isSpeedWanted: false), TrafficNeed.nothing);
    expect(need(const TrayStatus()), TrafficNeed.nothing);
    expect(need(connected, system: TraySystem.windows), TrafficNeed.nothing);
  });
}
