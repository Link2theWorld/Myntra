import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/tray.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/main.dart' show runApplication;
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/home_protection.dart';
import 'package:flutter/foundation.dart';

import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/verdict.dart';
import 'core_drive.dart';

/// The whole app, opened as `lib/main_concord.dart` opens it and worked by
/// what its buttons call. What it says is what its pages would show.
final class AppDrive implements Drive {
  AppDrive._(this._read);

  static Future<AppDrive> open(Node a, Node b) async {
    debugPrint = (message, {wrapWidth}) =>
        Machine.log('$message'.split('\n').take(3).join(' | '));
    final home = await Directory.systemTemp.createTemp('concord-e2e-app-');
    final root = Directory(await home.resolveSymbolicLinks());
    await runApplication(
      concord: (
        core: () => CoreController.concord(appPath.corePath),
        root: root,
      ),
    );
    final container = globalState.container;
    final drive = AppDrive._(container.read);
    await drive._until(() => container.read(initProvider), '软件开得起来');
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    container
      ..listen(isRunUpProvider, (_, _) => drive._shown = null)
      ..listen(isStartProvider, (_, up) => Machine.log('run up: $up'))
      ..listen(runStartingProvider, (_, on) => Machine.log('starting: $on'))
      ..listen(
        coreStatusProvider,
        (_, now) => Machine.log('Core: ${now.name}'),
      );
    drive._pages = Timer.periodic(_pagePeriod, (_) => drive._refresh());
    drive.usual = await drive.save('考场', [a.entry, b.entry]);
    await drive.use(drive.usual);
    // GitHub's Windows machines have no graphics card, so a window takes every
    // processor, and wintun's receive thread, the lowest there is, waits for
    // seconds. That would time the drawing and not the run.
    if (Platform.isWindows) await windowPort?.hide();
    return drive;
  }

  /// How often the home page asks for the state it shows.
  static const _pagePeriod = Duration(seconds: 2);

  final ProviderReader _read;
  late final Timer _pages;
  late final Profile usual;
  GuardStatus? _shown;

  bool get started => _read(isStartProvider);

  bool get _coreStarts => _read(coreStatusProvider) == CoreStatus.connecting;

  Future<void> _until(bool Function() done, String what) async {
    for (var i = 0; i < 300; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('没做到「$what」');
  }

  Future<void> _refresh() async {
    if (!_read(isRunUpProvider)) return;
    final status = await _read(coreHandlerProvider).getGuardStatus();
    if (_read(isRunUpProvider)) _shown = status;
  }

  /// The big button on the home page.
  void press() => _read(runStartingProvider) && !started
      ? _read(setupActionProvider.notifier).setRunning(false).ignore()
      : _read(commonActionProvider.notifier).toggleRunning();

  /// While a run comes back by itself, the button would end it.
  bool get _comesBack =>
      _read(runRecoveryProvider).phase == RecoveryPhase.reconnecting;

  @override
  Future<void> connect() async {
    if (started || _read(runStartingProvider) || _coreStarts) return;
    if (!_comesBack) press();
  }

  @override
  Future<void> disconnect() async {
    await _until(() => !_coreStarts, '核心起得来');
    if (started || _read(runStartingProvider) || _comesBack) press();
    await _until(() => !started, '断得开');
  }

  /// The group is the one the home page picks from.
  @override
  Future<void> pick(String server) => _read(
    proxiesActionProvider.notifier,
  ).changeProxy(groupName: _read(serverGroupProvider), proxyName: server);

  void mode(Mode mode) => _read(setupActionProvider.notifier).changeMode(mode);

  /// The shape a provider hands out: one group to pick from, which takes all
  /// that [rules] leave.
  static String profile(
    List<String> nodes, {
    List<String> rules = const [],
    String? extra,
  }) {
    final name = RegExp('name: ([^,}]+)');
    final names = nodes.map((node) => name.firstMatch(node)![1]).join(', ');
    return '''
${extra ?? ''}
proxies:
${nodes.map((node) => '  - $node').join('\n')}
proxy-groups:
  - {name: Proxy, type: select, proxies: [$names]}
rules: ['${[...rules, 'MATCH,Proxy'].join("', '")}']
''';
  }

  Future<Profile> save(String label, List<String> nodes, {String? extra}) =>
      saveText(label, profile(nodes, extra: extra));

  Future<Profile> saveText(String label, String text, {Profile? over}) =>
      _read(profilesActionProvider.notifier).saveLocalProfileBytes(
        utf8.encode(text),
        label: label,
        existingId: over?.id,
      );

  /// A subscription as it was when it was last fetched from [url].
  Future<Profile> saveFrom(String url, String label, List<String> nodes) async {
    final saved = await Profile.normal(label: label, url: url).saveFile(
      utf8.encode(profile(nodes)),
      validate: _read(coreHandlerProvider).validateProfile,
    );
    _read(profilesActionProvider.notifier).putProfile(saved);
    return saved;
  }

  /// As a tap that agrees to go out directly while nothing is connected.
  Future<void> refresh(Profile profile) => _read(
    profilesActionProvider.notifier,
  ).updateProfile(profile, showLoading: true, direct: true);

  Future<void> use(Profile profile) async =>
      _read(currentProfileIdProvider.notifier).value = profile.id;

  /// The app lets a change lie for two to ten seconds before it takes it up.
  Future<bool> applied() async {
    for (var i = 0; i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (await _read(setupActionProvider.notifier).inputsApplied()) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<Map<String, Claim>> says() async {
    final status = _read(isRunUpProvider) ? _shown : null;
    final home = HomeProtection.read(_read, currentAppLocalizations, status);
    return {'首页': _onHome(home.title), '菜单栏': ?_onTray()};
  }

  Claim _onHome(String title) {
    final l = currentAppLocalizations;
    if (title == l.guardProtected) return Claim.protected;
    if (title == l.guardBlocked || title == l.guardHeld) return Claim.blocked;
    if (title == l.runReconnectingBlocked || title == l.runLostBlocked) {
      return Claim.blocked;
    }
    if (title == l.guardExposed) return Claim.exposed;
    return title == l.connecting ? Claim.connecting : Claim.off;
  }

  /// Only the two pictures that take a side say anything.
  Claim? _onTray() {
    final tray = _read(trayStateProvider);
    final icon = appTray!.getTrayIcon(
      isStart: tray.isStart && !tray.suspended,
      tunEnable: tray.tunEnable,
      safeMode: tray.safeMode,
      monochrome: tray.monochromeTrayIcon,
      guardState: tray.guardState,
      serverGone: tray.serverGone,
      strict: tray.strict,
      unprotected: tray.unprotected,
      lost: tray.recovery != RecoveryPhase.none,
    );
    if (icon.contains('status_5')) return Claim.blocked;
    if (!icon.contains('status_6')) return null;
    return tray.unprotected ? Claim.off : Claim.exposed;
  }

  @override
  Future<void> reset() async {
    await helperReturns();
    await Machine.tellHelper(['--strict-off']);
    Future<void> tries(Future<void> Function() step) async {
      try {
        await step().timeout(const Duration(seconds: 20));
      } on Object catch (error) {
        Machine.log('reset: $error');
      }
    }

    await tries(() => _read(setupActionProvider.notifier).setRunning(false));
    await Machine.kill('concord');
    await Machine.tellHelper(['--release-kill-switch']);
    await use(usual);
    // The app saves no profile without a Core to look it over.
    await tries(_read(coreActionProvider.notifier).restartCore);
  }

  @override
  Future<void> close() async => _pages.cancel();
}
