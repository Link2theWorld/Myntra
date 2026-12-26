import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

const _options = CoreOptions(testUrl: 'http://$webTarget/');

Claim claimOf(GuardState state) => switch (state) {
  GuardState.protected => Claim.protected,
  GuardState.blocked => Claim.blocked,
  GuardState.exposed => Claim.exposed,
  GuardState.off => Claim.off,
};

/// launchd waits ten seconds before it starts a killed Helper again.
Future<bool> helperReturns() async {
  for (var i = 0; i < 160; i++) {
    final readiness = await helperClient.readiness(logFailure: i == 159);
    if (readiness == HelperReadiness.ready) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return false;
}

/// The shipped service, Helper and Core without the app around them.
final class CoreDrive implements Drive {
  CoreDrive._(this._home, this._profile);

  static Future<CoreDrive> open(Node a, Node b) async {
    final profile = File(await appPath.getProfilePath('1'));
    await profile.parent.create(recursive: true);
    final drive = CoreDrive._(await appPath.homeDirPath, profile);
    await drive.serve([a.entry, b.entry]);
    return drive;
  }

  final String _home;
  final File _profile;
  final service = ConcordService(appPath.corePath, helper: helperClient);
  var _started = false;

  /// Set before a run: each run applies it anew.
  Future<void> serve(List<String> nodes) => _profile.writeAsString('''
proxies:
${nodes.map((node) => '  - $node').join('\n')}
rules: ['MATCH,DIRECT']
''');

  @override
  Future<void> connect() async {
    try {
      await _connect();
    } on CoreMethodException catch (error) {
      if (error.details case ConcordEngineStatus(:final faults)) {
        for (final fault in faults) {
          Machine.log('${fault.service}: ${fault.reason}, ${fault.message}');
        }
      }
      rethrow;
    }
  }

  Future<void> _connect() async {
    if (service.capabilities == null) {
      await (_started ? service.restart() : service.start());
      _started = true;
      await service.initialize(_home);
    }
    await service.setupConfig(
      SetupParams(
        base: SetupBase(
          path: _profile.path,
          overlay: 'mode: global\nmixed-port: 0\ntun: {enable: true}',
        ),
        selectedMap: const {},
        options: _options,
      ),
    );
    await service.startListener();
  }

  /// A stop opens the block with or without a Core, but only a living one
  /// answers it.
  @override
  Future<void> disconnect() async {
    final alive = service.capabilities != null;
    try {
      await service.stopListener();
    } on CoreMethodException catch (_) {
      if (alive) rethrow;
    }
  }

  Future<void> killCore() async {
    await Machine.kill('concord');
    for (var i = 0; i < 60 && service.capabilities != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  @override
  Future<Map<String, Claim>> says() async {
    final status = await service.getGuardStatus();
    return {'断网保护': claimOf(status.state)};
  }

  @override
  Future<void> pick(String server) => service.selectProfileProxy(
    _profile.path,
    ChangeProxyParams(groupName: 'Myntra', proxyName: server),
  );

  Future<void> listenOn(int port) => service.updateConfig(
    PatchClashConfig(
      mixedPort: port,
    ).toUpdateParams(authentication: const [], options: _options),
  );

  Future<void> strict() =>
      service.invokeMethod(method: CoreMethod.coreGuardStrict, arguments: true);

  Future<void> allowDirect() =>
      service.invokeMethod(method: CoreMethod.coreGuardAllowDirect);

  Future<void> allowLan(List<String> networks) => service.invokeMethod(
    method: CoreMethod.coreLanAllowList,
    arguments: networks,
  );

  @override
  Future<void> reset() async {
    await Machine.thaw('concord');
    await Machine.thaw(Machine.helperProcess);
    if (Platform.isWindows) {
      await Machine.run('sc.exe', ['start', windowsHelperService]);
    }
    await helperReturns();
    await Machine.tellHelper(['--strict-off']);
    try {
      await disconnect();
    } on Object catch (_) {
      // The release below opens the network anyway.
    }
    await killCore();
    await Machine.tellHelper(['--release-kill-switch']);
  }

  @override
  Future<void> close() => service.close();
}
