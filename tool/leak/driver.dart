import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_update.dart' show UpdateReady;
import 'package:fl_clash/common/constant.dart' show disclaimerVersion;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

typedef _Json = Map<String, Object?>;

/// Takes one JSON command a line over loopback and answers each with one line.
/// The commands are what a person does in the app; only this file knows which
/// call stands behind each, so a rewritten app needs another copy of this file
/// and no change to the rig.
Future<void> serveLeakRig(int port) async {
  if (!const bool.fromEnvironment('LEAK_RIG')) {
    stderr.writeln('Build with --dart-define=LEAK_RIG=true.');
    exit(64);
  }
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
  server.listen((socket) {
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => unawaited(_answer(socket, line)), onError: (_) {});
  });
}

Future<void> _answer(Socket socket, String line) async {
  final command = jsonDecode(line) as _Json;
  _Json answer;
  try {
    answer = {'ok': true, 'value': await _run(command)};
  } catch (error) {
    answer = {'ok': false, 'error': '$error'};
  }
  try {
    socket.writeln(jsonEncode({'id': command['id'], ...answer}));
    await socket.flush();
  } on Object catch (_) {}
}

ProviderContainer? get _containerOrNull {
  try {
    return globalState.container;
  } on Error {
    return null;
  }
}

Future<Object?> _run(_Json command) async {
  final container = _containerOrNull;
  final verb = command['do'];
  if (verb == 'state') return container == null ? null : _state(container);
  if (container == null) throw StateError('The app is still starting');
  T read<T>(ProviderListenable<T> provider) => container.read(provider);
  final profiles = read(profilesActionProvider.notifier);
  switch (verb) {
    case 'accept_disclaimer':
      read(appSettingProvider.notifier).update(
        (state) => state.copyWith(acceptedDisclaimerVersion: disclaimerVersion),
      );
      await preferences.saveConfig(read(configProvider));
    case 'add_subscription':
      final before = {for (final profile in read(profilesProvider)) profile.id};
      await profiles.addProfileFromLink(
        command['url']! as String,
        label: command['name']! as String,
        navigate: false,
      );
      return read(
        profilesProvider,
      ).map((profile) => profile.id).where((id) => !before.contains(id)).single;
    case 'use_subscription':
      read(currentProfileIdProvider.notifier).value = command['id']! as int;
    case 'delete_subscription':
      await profiles.deleteProfile(command['id']! as int);
    case 'refresh_subscription':
      await profiles.refreshProfile(_profile(container, command));
    case 'make_due':
      read(profilesProvider.notifier).put(
        _profile(container, command).copyWith(
          lastUpdateDate: DateTime.now().subtract(const Duration(days: 30)),
          autoUpdateDuration: const Duration(minutes: 10),
        ),
      );
    case 'refresh_due':
      await profiles.autoUpdateProfiles();
    case 'break_subscription':
      final path = await appPath.getProfilePath('${command['id']}');
      await File(path).writeAsString(command['content']! as String);
    case 'refuse':
      final file = File(
        '${await appPath.homeDirPath}/refuse-${command['what']}',
      );
      command['on']! as bool
          ? await file.writeAsString('')
          : await file.exists()
          ? await file.delete()
          : null;
    case 'disconnect':
      read(commonActionProvider.notifier).abandonRun();
    case 'reconnect':
      read(recoveryActionProvider.notifier).reconnect(mayAsk: true);
    case 'press_connect':
      read(commonActionProvider.notifier).toggleRunning();
    case 'set_system_proxy':
      read(
        networkSettingProvider.notifier,
      ).update((state) => state.copyWith(systemProxy: command['on']! as bool));
    case 'set_pac':
      const own = '// own\n';
      read(networkSettingProvider.notifier).update(
        (state) => state.copyWith(
          pacMode: command['on']! as bool,
          pacScript:
              (command['own'] == true ? own : '') +
              state.pacScript.replaceFirst(own, ''),
        ),
      );
    case 'set_port':
      read(
        patchClashConfigProvider.notifier,
      ).update((state) => state.copyWith(mixedPort: command['port']! as int));
    case 'set_bypass_private_route':
      read(networkSettingProvider.notifier).update(
        (state) => state.copyWith(bypassPrivateRoute: command['on']! as bool),
      );
    case 'set_vpn_ipv6':
      read(
        vpnSettingProvider.notifier,
      ).update((state) => state.copyWith(ipv6: command['on']! as bool));
    case 'set_live':
      _setLive(container, command['what']! as String, command['on']! as bool);
    case 'set_tunnel':
      _setTunnel(container, command['what']! as String, command['on']! as bool);
    case 'tap_restart_notice':
      unawaited(read(setupActionProvider.notifier).restartVpn());
    case 'answer':
      final navigator = globalState.navigatorKey.currentState!;
      if (!navigator.canPop()) return false;
      navigator.pop(command['yes']! as bool);
      return true;
    case 'join_excluded_wifi':
      read(excludeSSIDsProvider.notifier).value = const ['leak-rig'];
      read(currentSSIDProvider.notifier).value = 'leak-rig';
    case 'add_links':
      final before = {for (final profile in read(profilesProvider)) profile.id};
      await profiles.addShareLinks([
        for (final link in command['links']! as List) '$link',
      ]);
      return [
        for (final profile in read(profilesProvider))
          if (!before.contains(profile.id)) profile.id,
      ];
    case 'backup':
      return read(backupActionProvider.notifier).backup((archive) async {
        await File(archive).copy(command['path']! as String);
        return true;
      });
    case 'restore':
      await read(
        backupActionProvider.notifier,
      ).restore(RestoreOption.all, (_) async => command['path']! as String);
    case 'install_update':
      read(updateDownloadStateProvider.notifier).value = UpdateReady(
        command['tag']! as String,
        command['path']! as String,
        sha256: command['sha256'] as String?,
      );
      unawaited(read(commonActionProvider.notifier).installUpdate());
    case 'data':
      return {
        'config': read(configProvider),
        'subscriptions': read(profilesProvider),
      };
    case 'restart_core':
      unawaited(
        read(
          coreActionProvider.notifier,
        ).restartCore().then<void>((_) {}, onError: (Object _) {}),
      );
    case 'quit_for_update':
      unawaited(read(systemActionProvider.notifier).exitForUpdate());
    case 'quit':
      unawaited(read(systemActionProvider.notifier).handleExit());
    default:
      throw ArgumentError.value(verb, 'do');
  }
  return null;
}

/// Each setting a running Core takes in on the spot.
void _setLive(ProviderContainer container, String what, bool on) {
  final patch = container.read(patchClashConfigProvider.notifier);
  switch (what) {
    case 'mode':
      patch.update(
        (state) => state.copyWith(mode: on ? Mode.rule : Mode.global),
      );
    case 'ipv6':
      patch.update((state) => state.copyWith(ipv6: on));
    case 'lan':
      patch.update((state) => state.copyWith(allowLan: on));
    case 'log':
      patch.update(
        (state) =>
            state.copyWith(logLevel: on ? LogLevel.info : LogLevel.error),
      );
    case 'at_once':
      patch.update((state) => state.copyWith(tcpConcurrent: !on));
    default:
      throw ArgumentError.value(what, 'what');
  }
}

/// Each setting only another tunnel takes in, switched between two values.
void _setTunnel(ProviderContainer container, String what, bool on) {
  final vpn = container.read(vpnSettingProvider.notifier);
  final network = container.read(networkSettingProvider.notifier);
  final patch = container.read(patchClashConfigProvider.notifier);
  switch (what) {
    case 'ipv6':
      vpn.update((state) => state.copyWith(ipv6: on));
    case 'dns':
      vpn.update((state) => state.copyWith(dnsHijacking: on));
    case 'apps':
      vpn.update(
        (state) => state.copyWith(
          accessControlProps: state.accessControlProps.copyWith(
            enable: on,
            mode: AccessControlMode.rejectSelected,
            rejectList: const ['com.android.settings'],
          ),
        ),
      );
    case 'system_proxy':
      vpn.update((state) => state.copyWith(systemProxy: !on));
    case 'bypass':
      network.update(
        (state) => state.copyWith(
          bypassDomain: on ? const ['bypassed.example'] : const [],
        ),
      );
    case 'routes':
      network.update((state) => state.copyWith(bypassPrivateRoute: !on));
    case 'stack':
      patch.update(
        (state) =>
            state.copyWith.tun(stack: on ? TunStack.gvisor : TunStack.mips),
      );
    case 'mtu':
      patch.update((state) => state.copyWith.tun(mtu: on ? 1400 : 9000));
    case 'congestion':
      patch.update(
        (state) =>
            state.copyWith.tun(congestionController: on ? 'bbr' : 'cubic'),
      );
    default:
      throw ArgumentError.value(what, 'what');
  }
}

Profile _profile(ProviderContainer container, _Json command) => container
    .read(profilesProvider)
    .firstWhere((profile) => profile.id == command['id']);

_Json _state(ProviderContainer container) {
  final recovery = container.read(runRecoveryProvider);
  return {
    'ready': container.read(initProvider),
    'connected': container.read(isStartProvider),
    'recovery': recovery.phase.name,
    'reason': recovery.reason,
    'core': container.read(coreStatusProvider).name,
    'guard': container.read(coreGuardStateProvider).name,
    'authorized':
        container.read(authorizedTunEnableProvider) ==
        TunAuthorizationState.authorized,
    'subscription': container.read(currentProfileIdProvider),
    'ipv6': container.read(vpnSettingProvider).ipv6,
    'port': container.read(patchClashConfigProvider).mixedPort,
    'system_proxy': container.read(networkSettingProvider).systemProxy,
  };
}
