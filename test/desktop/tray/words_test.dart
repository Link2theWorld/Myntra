import 'package:fl_clash/desktop/tray/status.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final cases = <(String, TrayStatus, String)>[
    (
      'safe mode',
      const TrayStatus(isSafeMode: true, isConnected: true),
      'Myntra（安全模式）',
    ),
    (
      'before the app has started',
      const TrayStatus(isStarted: false),
      'Myntra',
    ),
    (
      'connecting again',
      const TrayStatus(recovery: TrayRecovery.connecting),
      'Myntra - 正在重连…',
    ),
    (
      'connecting again behind the guard',
      const TrayStatus(recovery: TrayRecovery.connecting, isBlocked: true),
      'Myntra - 网络已拦住，正在重连…',
    ),
    (
      'not connected again',
      const TrayStatus(recovery: TrayRecovery.failed, isStrict: true),
      'Myntra - 没能重新连上',
    ),
    (
      'not connected again, behind the guard',
      const TrayStatus(recovery: TrayRecovery.failed, isBlocked: true),
      'Myntra - 网络已拦住，没能重新连上',
    ),
    ('paused', const TrayStatus(isPaused: true), 'Myntra - 保护已暂停'),
    ('not connected', const TrayStatus(), 'Myntra - 未连接'),
    (
      'strict, and holding everything back',
      const TrayStatus(isStrict: true, isBlocked: true),
      'Myntra - 连接前全部拦截',
    ),
    ('strict', const TrayStatus(isStrict: true), 'Myntra - 未连接'),
    (
      'strict without its guard',
      const TrayStatus(isStrict: true, isGuardBroken: true),
      'Myntra - 保护失效',
    ),
    (
      'connected, and everything blocked',
      const TrayStatus(isConnected: true, isBlocked: true, isGuardBroken: true),
      'Myntra - 已拦截全部流量',
    ),
    (
      'connected without its guard',
      const TrayStatus(isConnected: true, isGuardBroken: true),
      'Myntra - 保护失效',
    ),
    (
      'connected to a server that is gone',
      const TrayStatus(isConnected: true, isServerGone: true),
      'Myntra - 正在用的服务器已从订阅中移除，流量已拦住。选一台新的就恢复。',
    ),
    ('connected', const TrayStatus(isConnected: true), 'Myntra'),
  ];

  for (final (name, status, label) in cases) {
    test(name, () => expect(words.label(status), label));
  }

  test('nothing is said to be blocked that is not known to be', () {
    for (final (_, status, label) in cases) {
      if (!status.isBlocked && !status.isServerGone) {
        expect(label, isNot(contains('拦')));
      }
    }
  });
}
