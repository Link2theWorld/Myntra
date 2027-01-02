import 'package:fl_clash/desktop/tray/menu.dart';
import 'package:fl_clash/desktop/tray/status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import 'support.dart';

void main() {
  const routes = ['—', '全局 ✓', '国内直连', '—'];
  const connecting = TrayRecovery.connecting;
  const failed = TrayRecovery.failed;
  final cases = <(String, TrayStatus, List<String>)>[
    (
      'connected',
      const TrayStatus(isConnected: true),
      ['显示', '断开', ...routes, '暂停保护', '—', '退出'],
    ),
    (
      'not connected',
      const TrayStatus(isChinaDirect: true),
      ['显示', '连接', '—', '全局', '国内直连 ✓', '—', '暂停保护', '—', '退出'],
    ),
    (
      'paused',
      const TrayStatus(isPaused: true),
      ['显示', '连接', ...routes, '暂停保护 ✓', '—', '退出'],
    ),
    (
      'without a guard',
      const TrayStatus(hasGuard: false, isConnected: true),
      ['显示', '断开', ...routes, '退出'],
    ),
    (
      'without a guard, and blocked all the same',
      const TrayStatus(hasGuard: false, isBlocked: true),
      ['显示', '连接', ...routes, '允许直连…', '—', '退出'],
    ),
    (
      'strict, and holding everything back',
      const TrayStatus(isStrict: true, isBlocked: true),
      ['显示', '连接', ...routes, '允许直连…', '—', '退出'],
    ),
    (
      'strict and connected',
      const TrayStatus(isStrict: true, isConnected: true, isBlocked: true),
      ['显示', '断开', ...routes, '退出'],
    ),
    (
      'connecting again',
      const TrayStatus(recovery: connecting, isBlocked: true),
      ['显示', '(网络已拦住，正在重连…)', '断开', ...routes, '暂停保护', '—', '退出'],
    ),
    (
      'not connected again, and held back',
      const TrayStatus(recovery: failed, isBlocked: true),
      ['显示', '(网络已拦住，没能重新连上)', '重新连接', '断开', ...routes, '暂停保护', '—', '退出'],
    ),
    (
      'not connected again, and nothing held back',
      const TrayStatus(recovery: failed),
      ['显示', '(没能重新连上)', '重新连接', ...routes, '暂停保护', '—', '退出'],
    ),
    (
      'not connected again, and strict',
      const TrayStatus(recovery: failed, isBlocked: true, isStrict: true),
      ['显示', '(网络已拦住，没能重新连上)', '重新连接', ...routes, '允许直连…', '—', '退出'],
    ),
  ];

  String text(TrayRow row) => switch (row) {
    TrayRow(kind: TrayRowKind.line) => '—',
    TrayRow(enabled: false) => '(${row.label})',
    TrayRow(ticked: true) => '${row.label} ✓',
    _ => row.label,
  };

  for (final (name, status, expected) in cases) {
    test(name, () {
      final rows = trayRows(status, words);
      expect(rows.map(text), expected);
      final named = rows.where((row) => row.kind != TrayRowKind.line);
      expect(named.map((row) => row.id).toSet(), hasLength(named.length));
      for (final row in named.where((row) => row.enabled)) {
        expect(TrayAction.of(row.id), isNotNull, reason: row.id);
      }
    });
  }

  test('every combination has one route, and no two lines together', () {
    for (int bits = 0; bits < 1 << 7; bits++) {
      bool bit(int nth) => bits & 1 << nth != 0;
      for (final recovery in TrayRecovery.values) {
        final rows = trayRows(
          TrayStatus(
            isConnected: bit(0),
            isStrict: bit(1),
            isBlocked: bit(2),
            hasGuard: bit(3),
            isPaused: bit(4),
            isChinaDirect: bit(5),
            isGuardBroken: bit(6),
            recovery: recovery,
          ),
          words,
        );
        final route = rows.where((row) => row.id.startsWith('route.'));
        expect(route.where((row) => row.ticked), hasLength(1));
        final lines = [for (final row in rows) row.kind == TrayRowKind.line];
        for (int nth = 1; nth < lines.length; nth++) {
          expect(lines[nth] && lines[nth - 1], isFalse);
        }
        expect(rows.first.id, 'show');
        expect(rows.last.id, 'exit');
      }
    }
  });

  test('a row never means the opposite of what an older menu says', () {
    TrayRow pause(TrayStatus status) =>
        trayRows(status, words).singleWhere((row) => row.label == words.pause);
    expect(
      pause(const TrayStatus()).id,
      isNot(pause(const TrayStatus(isPaused: true)).id),
    );
    final toggles = {
      for (final status in const [
        TrayStatus(),
        TrayStatus(isConnected: true),
        TrayStatus(recovery: failed),
      ])
        trayRows(status, words)[status.isRecovering ? 2 : 1].id,
    };
    expect(toggles, {'connect', 'disconnect', 'reconnect'});
  });

  test('what asks first brings the window', () {
    final brings = {
      for (final action in TrayAction.values)
        if (action.showsWindow) action,
    };
    expect(brings, {TrayAction.show, TrayAction.pause, TrayAction.exit});
    for (final row in trayRows(const TrayStatus(isConnected: true), words)) {
      final action = TrayAction.of(row.id);
      final isShown = action != null && brings.contains(action);
      expect(row.runs, isShown ? Runs.showWindow : Runs.notifyOnly);
    }
  });

  test('the keys are beside the two that have a shortcut', () {
    final rows = trayRows(
      const TrayStatus(showKeys: '⌃⌥V', toggleKeys: '⌃⌥S'),
      words,
    );
    expect(
      {
        for (final row in rows)
          if (row.shortcut != null) row.id: row.shortcut,
      },
      {'show': '⌃⌥V', 'connect': '⌃⌥S'},
    );
    expect(
      trayRows(const TrayStatus(), words).map((row) => row.shortcut).toSet(),
      {null},
    );
  });
}
