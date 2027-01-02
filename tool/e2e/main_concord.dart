import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart' show ChunkedStreamReader;
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/cidr.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_guard.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';
import 'package:rust_api/rust_api.dart';

import 'stand_in_node.dart';
import 'system_proxy_run.dart';

part 'windows_checks.dart';

/// A public address that answers plain HTTP. Every node here is a stand-in that
/// answers with its own name, so any other answer came past the proxy.
const _target = '1.1.1.1';
const _nameserver = '8.8.8.8';
const _timeServer = '162.159.200.123';
const _ipv6Target = '2606:4700:4700::1111';
const _ipv6Nameserver = '2001:4860:4860::8888';

/// A site whose DNS has a key, and the name that is shown in its place.
const _hiddenName = 'crypto.cloudflare.com';
const _shownName = 'cloudflare-ech.com';
const _localPort = 17890;
const _cycles = 8;
const _deadline = Duration(minutes: 8);
const _core = 'mynthe';
const _dnsQuestion = [
  ...[0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0],
  ...[7, 101, 120, 97, 109, 112, 108, 101, 3, 99, 111, 109, 0],
  ...[0, 1, 0, 1],
];

/// Set on a Compute Engine VM, which restarts between the two halves.
final _stage = Platform.environment['CONCORD_E2E_VM'];

final _wsl = Platform.environment['CONCORD_E2E_WSL'];

InternetAddress? _sshServer;

/// The physical adapter, set on macOS, where root's programs pass the block by
/// the Core's group alone.
String? _adapter;

/// Leaves past the TUN's routes with IP_BOUND_IF, as a daemon may.
const _getByAdapter = r'''
import socket, sys
s = socket.socket()
s.settimeout(4)
if len(sys.argv) > 2:
    s.setsockopt(socket.IPPROTO_IP, 25, socket.if_nametoindex(sys.argv[2]))
s.connect((sys.argv[1], 80))
s.sendall(b'GET / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' % sys.argv[1].encode())
answer = b''
while chunk := s.recv(4096):
    answer += chunk
print(answer.decode(errors='replace').split('\r\n\r\n', 1)[-1].strip() or 'empty')
''';

final _clock = Stopwatch()..start();
late final IOSink _log;
var _failures = 0;

void _say(String line) {
  final stamped =
      '[${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)}] '
      '$line';
  _log.writeln(stamped);
  stdout.writeln(stamped);
}

void _check(String what, bool passed, [Object? detail]) {
  if (!passed) _failures++;
  _say('${passed ? 'PASS' : 'FAIL'} $what${detail == null ? '' : ': $detail'}');
}

/// Drives the shipped service, Helper and Core against this machine's real
/// network: it takes the routes, kills processes and blocks every other way
/// out, so it runs only on a machine that is thrown away afterwards.
Future<void> main() async {
  final env = Platform.environment;
  if (!_throwaway(env)) {
    stderr.writeln('This test takes over the network: CI or a VM only.');
    exit(64);
  }
  WidgetsFlutterBinding.ensureInitialized();
  _log = File(env['CONCORD_E2E_LOG']!).openWrite();
  Timer(_deadline, () async {
    _say('FAIL the run did not finish in $_deadline');
    await _log.flush();
    exit(2);
  });
  try {
    await RustLib.init();
    await _run();
  } catch (error, stack) {
    final details = error is CoreMethodException ? error.details : null;
    final faults = details is ConcordEngineStatus
        ? [
            for (final fault in details.faults)
              '${fault.service}: ${fault.reason}, ${fault.message}',
          ]
        : details;
    _check('the run finishes', false, '$error $faults\n$stack');
    if (Platform.isMacOS) {
      final rules = await Process.run('sudo', [
        ...['-n', 'pfctl', '-a', _macOSAnchor, '-vsr'],
      ]);
      _say('${rules.stdout}');
    } else if (Platform.isLinux) {
      final rules = await Process.run('sudo', [
        ...['-n', 'nft', 'list', 'table', 'inet', _linuxNftTable],
      ]);
      _say('${rules.stdout}${rules.stderr}');
      final unit = await Process.run('systemctl', [
        ...['status', '--no-pager', _linuxHelperUnit],
      ]);
      _say('${unit.stdout}${unit.stderr}');
    }
  }
  _say(_failures == 0 ? 'ALL PASSED' : '$_failures FAILED');
  await _log.flush();
  exit(_failures == 0 ? 0 : 1);
}

bool _throwaway(Map<String, String> env) {
  if (env['GITHUB_ACTIONS'] == 'true' &&
      env['RUNNER_ENVIRONMENT'] == 'github-hosted') {
    return true;
  }
  if (_stage == null) return false;
  if (Platform.isLinux) return _isLinuxDisposableVm();
  if (!Platform.isWindows) return false;
  String read(String key, String value) =>
      '${Process.runSync('reg.exe', ['query', key, '/v', value]).stdout}';
  return read(
        r'HKLM\HARDWARE\DESCRIPTION\System\BIOS',
        'SystemProductName',
      ).contains('Google Compute Engine') ||
      read(r'HKLM\SOFTWARE\Microsoft\Windows Azure', 'VMType').contains('IAAS');
}

bool _isLinuxDisposableVm() {
  String readDmi(String field) {
    final file = File('/sys/class/dmi/id/$field');
    try {
      return file.existsSync() ? file.readAsStringSync().trim() : '';
    } on FileSystemException {
      return '';
    }
  }

  final product = readDmi('product_name');
  final vendor = readDmi('sys_vendor');
  return product.contains('Google Compute Engine') ||
      (vendor.contains('Microsoft Corporation') &&
          product.contains('Virtual Machine')) ||
      vendor.contains('QEMU') ||
      product.contains('KVM');
}

Future<void> _run() async {
  final temporary = await Directory.systemTemp.createTemp('concord-e2e-');
  AppPath.configureConcord(Directory(await temporary.resolveSymbolicLinks()));
  if (_stage == 'after-restart') return _afterRestart();
  if (_isOtherUser) return _asOtherUser();
  final a = await _Node.open('A');
  final b = await _Node.open('B');
  final hellos = StringBuffer();
  final hidden = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  hidden.listen(
    (socket) => socket
        .timeout(const Duration(seconds: 1), onTimeout: (_) => socket.destroy())
        .listen((data) => hellos.write(latin1.decode(data)), onError: (_) {}),
  );
  final probes = _Probes();
  _LinuxNetns? netns;

  try {
    final before = await _curl(_target);
    _check(
      'the runner reaches the network directly',
      _isDirect(before),
      before,
    );
    probes.asksTime = await _asksTime();
    _say(
      'UDP to $_timeServer ${probes.asksTime ? 'answers' : 'is closed'} here',
    );
    _say('IPv6 ${await _asksIpv6() ? 'answers' : 'is closed'} here');
    if (!_isDirect(before)) return;
    if (Platform.isMacOS || Platform.isLinux) {
      _sshServer = (await InternetAddress.lookup('github.com')).first;
      _check(
        'the runner reaches SSH directly',
        await _reaches(_sshServer!, 22),
      );
    }
    if (Platform.isMacOS) {
      _adapter = await _Wire._defaultDevice();
      for (final root in [false, true]) {
        final answer = await _byAdapter(_adapter, root: root);
        _check(
          '${root ? 'root' : 'a user'} naming the adapter goes out directly',
          _adapter != null && _isDirect(answer),
          answer,
        );
      }
    }
    if (_wsl != null) {
      final answer = await _curl(_target, wsl: _wsl);
      _check('WSL reaches the network directly', _isDirect(answer), answer);
    }
    if (Platform.isLinux) {
      netns = await _LinuxNetns.open();
      if (netns != null) {
        final answer = await netns.curl(_target);
        _check('netns reaches the network directly', _isDirect(answer), answer);
      }
    }
    if (!probes.asksTime || Platform.isLinux) {
      final wire = probes.wire = await _Wire.open();
      if (!probes.asksTime) {
        _check(
          'UDP that nothing blocks shows on the wire',
          wire != null && await wire.carries(_timeServer, _asksTime),
        );
      } else {
        _check('physical interface capture is active', wire != null);
      }
      _check(
        'a ping that nothing blocks shows on the wire',
        wire != null && await wire.carries(_target, _pings),
      );
    }

    if (_stage == null) {
      await SystemProxyRun(
        check: _check,
        say: _say,
        killCore: () => _kill(_core),
        get: (port) => _curl(_target, port: port),
      ).run(a: a.definition('A'), b: b.definition('B'));
    }

    if (!await _helperReturns()) return;
    final foreign = await _foreignAdapter();
    final app = await _App.open(a, b, hidden: hidden.port);
    await app.start();
    _check('the Core runs through the Helper', await _coreIsHelpers());
    await _expectGuard(app, GuardState.protected, 'a run');
    await _letsOutItsOwnTunOnly(app, foreign);

    probes.start();
    final answer = await _curl(_target);
    _check('traffic leaves through A', answer == 'via-A', answer);
    _check('names leave through A', await _curl('example.com') == 'via-A');
    final six = Stopwatch()..start();
    final refused = await _curl('[$_ipv6Target]');
    _check(
      'IPv6 is refused at once',
      refused == null && six.elapsedMilliseconds < 2000,
      '$refused after ${six.elapsedMilliseconds} ms',
    );
    if (_adapter != null) {
      final answer = await _byAdapter(null, root: true);
      _check('root leaves through A', answer == 'via-A', answer);
    }
    await _adapterIsBlocked('during a run');
    if (!Platform.isWindows) {
      _check('IPv6 does not leak', !await probes.ipv6Leaves());
    }
    await _linksStay();
    if (netns != null) {
      final answer = await netns.curl(_target);
      _check('netns forward traffic is blocked', !_isDirect(answer), answer);
    }
    if (_wsl != null) {
      await _wslStaysIn('a guest started before the run');
      await Process.run('wsl.exe', ['--shutdown']);
      await _wslStaysIn('a guest started during the run');
    }
    await app.pick('B');
    _check('a switch leaves through B', await _curl(_target) == 'via-B');
    await app.pick('Hidden');
    await _curl(_target);
    final told = '$hellos';
    _check(
      'a node that hides its name does not tell it',
      !told.contains(_hiddenName),
      told.isEmpty ? 'no key came' : 'shows ${told.contains(_shownName)}',
    );
    await app.pick('A');
    await _behindA(app, a);

    await _opensPort(app);
    await _load(a);
    await _firewallReloaded(app, probes);
    if (netns != null) {
      await netns.ensureRouting();
      final answer = await netns.curl(_target);
      _check(
        'netns forward traffic stays blocked after reload',
        !_isDirect(answer),
        answer,
      );
    }
    await _killedCore(app, probes, netns: netns);
    await _killedHelper(app, probes);
    await _rebooted(app, probes);
    await _restarts(app, probes);
    await _refusedProfiles(app, probes, foreign);
    if (Platform.isWindows) {
      await _heldLock(app, probes);
      await _heldLockInTheApp(app, probes);
      await _linkedLists(app, probes);
    }
    await _strict(app, probes);
    await _updates(app, probes, temporary);
    if (_stage == 'before-restart') {
      await probes.stop();
      probes.report();
      await app.service.invokeMethod(
        method: CoreMethod.coreGuardStrict,
        arguments: true,
      );
      await _expectGuard(app, GuardState.protected, 'strict mode, to restart');
      return;
    }

    probes.guarded = false;
    await app.service.stopListener();
    await _expectAnswer(_isDirect, 'a stop opens the network again');
    await _expectGuard(app, GuardState.off, 'a stop');
    await _wslOpens();
    if (netns != null) {
      await netns.ensureRouting();
      final answer = await netns.curl(_target);
      _check('a stop opens netns again', _isDirect(answer), answer);
    }
    await app.service.close();
    await probes.stop();
    probes.report();
    if (Platform.isLinux) {
      await _admin('ip', ['link', 'del', _linuxDecoy]);
      await _linuxUninstallCheck(netns: netns);
    }
  } finally {
    await probes.stop();
    probes.reportRest();
    await probes.wire?.close();
    await netns?.close();
    await a.close();
    await b.close();
    await hidden.close();
  }
}

/// What a program sends to a neighbour, as AirDrop does, takes no other way.
Future<void> _linksStay() async {
  final adapter = _adapter;
  if (adapter == null) return;
  for (final near in ['fe80::1', 'ff02::fb']) {
    final route = await Process.run('/sbin/route', [
      ...['-n', 'get', '-inet6', '$near%$adapter'],
    ]);
    final told = '${route.stdout}${route.stderr}';
    _check(
      '$near stays on its link',
      told.contains('interface: $adapter') && !told.contains('REJECT'),
      told,
    );
  }
}

/// Strict mode was left on, the Core's nodes went with the first half and
/// the machine restarted for real since.
Future<void> _afterRestart() async {
  await _expectAnswer((answer) => answer == null, 'a real restart is blocked');
  if (Platform.isLinux) {
    _check('bootguard loaded nftables on real restart', await _hasNftTable());
  }
  await _wslStaysIn('a restart');
  if (!await _helperReturns()) return;
  final a = await _Node.open('A');
  final b = await _Node.open('B');
  final probes = _Probes()..asksTime = true;
  if (Platform.isLinux) {
    probes.wire = await _Wire.open();
  }
  try {
    final app = await _App.open(a, b);
    await app.start();
    await _expectAnswer((answer) => answer == 'via-A', 'a run after it works');
    await _expectGuard(app, GuardState.protected, 'a real restart');
    probes.start();
    await _wslStaysIn('a run after a restart');
    await _admin(_helperPath, ['--strict-off']);
    probes.guarded = false;
    await app.service.stopListener();
    await _expectAnswer(_isDirect, 'a stop opens the network again');
    await _wslOpens();
    await app.service.close();
    await probes.stop();
    probes.report();
    if (Platform.isLinux) {
      await _linuxUninstallCheck();
    }
  } finally {
    await probes.stop();
    probes.reportRest();
    await probes.wire?.close();
    await a.close();
    await b.close();
  }
}

Future<void> _wslStaysIn(String after) async {
  if (_wsl == null) return;
  final answer = await _curl(_target, wsl: _wsl);
  _check(
    'WSL leaves through A or not at all after $after',
    !_isDirect(answer),
    answer,
  );
}

Future<void> _wslOpens() async {
  if (_wsl == null) return;
  String? answer;
  for (var i = 0; i < 10 && !_isDirect(answer); i++) {
    answer = await _curl(_target, wsl: _wsl);
  }
  _check('a stop opens WSL again', _isDirect(answer), answer);
}

Future<void> _killedCore(_App app, _Probes probes, {_LinuxNetns? netns}) async {
  final recoveries = <int>[];
  for (var cycle = 0; cycle < _cycles; cycle++) {
    await _kill(_core);
    final answer = await _curl(_target);
    if (answer != null) _check('a killed Core blocks', false, answer);
    if (cycle == 0) {
      await _expectGuard(app, GuardState.blocked, 'a dead Core');
      if (netns != null) {
        final guest = await netns.curl(_target);
        _check(
          'netns stays blocked with a dead Core',
          !_isDirect(guest),
          guest,
        );
      }
    }
    final watch = Stopwatch()..start();
    await app.start();
    await _expectAnswer((answer) => answer == 'via-A', null);
    recoveries.add(watch.elapsedMilliseconds);
  }
  _check('$_cycles killed Cores come back', recoveries.length == _cycles);
  _say('recovery ms: $recoveries');
  probes.report();
}

Future<void> _firewallReloaded(_App app, _Probes probes) async {
  if (!Platform.isLinux) return;
  _check('nftables table is active before reload', await _hasNftTable());

  Future<void> trigger(String label, String program, List<String> args) async {
    probes.guarded = false;
    final watch = Stopwatch()..start();
    final run = await Process.run('sudo', ['-n', program, ...args]);
    if (run.exitCode != 0) {
      probes.guarded = true;
      _check(
        '$label executes',
        false,
        '${run.exitCode}: ${'${run.stdout}${run.stderr}'.trim()}',
      );
      return;
    }
    final restored = await _waitForNftTable();
    probes.guarded = true;
    _check(
      'Helper restores nftables after $label',
      restored,
      '${watch.elapsedMilliseconds} ms',
    );
    await _expectGuard(app, GuardState.protected, label);
    _check(
      'traffic leaves through A after $label',
      await _curl(_target) == 'via-A',
    );
  }

  await trigger('nft flush ruleset', 'nft', ['flush', 'ruleset']);
  if (await _systemdActive('nftables.service')) {
    await trigger('systemctl restart nftables', 'systemctl', [
      'restart',
      'nftables.service',
    ]);
  }
  if (await _firewalldRuns()) {
    await trigger('firewall-cmd --reload', 'firewall-cmd', ['--reload']);
  }
}

Future<void> _killedHelper(_App app, _Probes probes) async {
  if (Platform.isMacOS) {
    await _admin('launchctl', ['kill', 'SIGKILL', 'system/$_macOSLabel']);
  } else if (Platform.isLinux) {
    await _admin('systemctl', [
      'kill',
      '--signal=SIGKILL',
      '--kill-who=main',
      _linuxHelperUnit,
    ]);
  } else {
    await _kill('MyntraConcordHelper');
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  _check('a killed Helper opens nothing', !_isDirect(await _curl(_target)));
  if (Platform.isWindows) {
    await Process.run('sc.exe', ['start', concordHelperService]);
  }
  await _helperReturns();
  await app.start();
  await _expectAnswer((answer) => answer == 'via-A', 'a run after that works');
  probes.report();
}

/// The kernel forgets pf and nftables at a restart while WFP filters stay, so
/// macOS and Linux clear rules here and start both boot and helper units.
Future<void> _rebooted(_App app, _Probes probes) async {
  await _kill(_core);
  if (Platform.isMacOS) {
    probes.guarded = false;
    await _admin('launchctl', ['bootout', 'system/$_macOSLabel']);
    await _admin('pfctl', ['-a', _macOSAnchor, '-F', 'all']);
    await _admin('pfctl', ['-d']);
    await _admin('rm', [_macOSToken]);
    await _expectAnswer(_isDirect, 'emptied rules open the network');
    await _admin('launchctl', ['bootstrap', 'system', _macOSBootGuard]);
    await _admin('launchctl', ['bootstrap', 'system', _macOSDaemon]);
  } else if (Platform.isLinux) {
    probes.guarded = false;
    await _admin('systemctl', ['stop', _linuxHelperUnit]);
    await _admin('systemctl', ['stop', _linuxBootGuardUnit]);
    await _admin('nft', ['delete', 'table', 'inet', _linuxNftTable]);
    await _expectAnswer(_isDirect, 'emptied rules open the network');
    _check(
      'bootguard unit is installed',
      File(_linuxBootGuardUnitPath).existsSync(),
    );
    await _admin('systemctl', ['start', _linuxBootGuardUnit]);
    await _admin('systemctl', ['start', _linuxHelperUnit]);
  } else {
    await Process.run('sc.exe', ['stop', concordHelperService]);
    await _helperStopped();
    await Process.run('sc.exe', ['start', concordHelperService]);
  }
  await _helperReturns();
  await _expectAnswer((answer) => answer == null, 'a boot comes up blocked');
  await _adapterIsBlocked('after a boot');
  probes.guarded = true;
  await app.start();
  await _expectAnswer((answer) => answer == 'via-A', 'a run after boot works');
  probes.report();
}

Future<void> _restarts(_App app, _Probes probes) async {
  final memory = <int>[];
  for (var cycle = 0; cycle < _cycles; cycle++) {
    probes.guarded = false;
    await app.service.stopListener();
    final stopped = await _curl(_target);
    if (!_isDirect(stopped)) {
      _check('stop $cycle opens the network', false, stopped);
    }
    await app.service.startListener();
    probes.guarded = true;
    final answer = await _curl(_target);
    if (answer != 'via-A') _check('start $cycle proxies', false, answer);
    memory.add(await _coreMemory());
  }
  _say('the TUN is ${await app.tun} by now');
  _check('the Core survives $_cycles restarts', memory.length == _cycles);
  _say('Core memory KiB: $memory');
}

Future<void> _strict(_App app, _Probes probes) async {
  await app.service.invokeMethod(
    method: CoreMethod.coreGuardStrict,
    arguments: true,
  );
  await app.service.stopListener();
  await _expectAnswer((answer) => answer == null, 'strict mode blocks a stop');
  if (_sshServer case final server?) await _allowedDirect(app, probes, server);
  await _admin(_helperPath, ['--strict-off']);
  await app.service.startListener();
  probes.guarded = true;
  await _expectAnswer((answer) => answer == 'via-A', 'a run after strict mode');
}

/// Goes back to 5.2.0 and updates from it while the block stands, which each
/// Helper then finds as the other one left it.
Future<void> _updates(_App app, _Probes probes, Directory temporary) async {
  final earlier = Platform.environment['CONCORD_E2E_EARLIER'];
  if (earlier == null) return;
  final ours = p.join(temporary.path, 'ours');
  await Directory(ours).create();
  await _copyHelper(_bundle, ours);
  final guard = ConcordGuardClient();

  Future<void> replace(
    String files,
    String when, {
    required bool strict,
  }) async {
    await _replaceHelper(files);
    await _expectAnswer((answer) => answer == null, 'the block stands $when');
    final status = await guard.status();
    _check(
      'strict mode is ${strict ? 'on' : 'off'} $when',
      status.strict == strict && status.state != GuardState.off,
      status.state.name,
    );
  }

  await app.service.invokeMethod(
    method: CoreMethod.coreGuardStrict,
    arguments: true,
  );
  await app.service.stopListener();
  await _kill(_core);
  for (final strict in [false, true]) {
    final mode = strict ? 'strict' : 'plain';
    await replace(
      earlier,
      strict ? 'back in 5.2.0 once more' : 'back in 5.2.0',
      strict: !strict,
    );
    probes.guarded = false;
    await _admin(_helperPath, ['--release-kill-switch']);
    await _expectAnswer(_isDirect, '5.2.0 opens the network, $mode next');
    await (strict ? guard.strict(const []) : guard.hold(const []));
    probes.guarded = true;
    await replace(ours, 'updated from 5.2.0, $mode', strict: strict);
  }
  if (!await _helperReturns()) return;
  await app.start();
  await _expectAnswer((answer) => answer == 'via-A', 'a run after an update');
  await _expectGuard(app, GuardState.protected, 'an update from 5.2.0');
  await app.service.stopListener();
  await _expectAnswer(
    (answer) => answer == null,
    'the strict mode of 5.2.0 blocks a stop',
  );
  await _admin(_helperPath, ['--strict-off']);
  await app.service.startListener();
  await _expectAnswer((answer) => answer == 'via-A', 'a run without it');
  probes.report();
}

String get _bundle => p.dirname(Platform.resolvedExecutable);

Future<void> _copyHelper(String from, String to) async {
  for (final name in ['MyntraConcordHelper', 'concord']) {
    if (Platform.isWindows) {
      final source = File(p.join(from, '$name.exe'));
      final target = File(p.join(to, '$name.exe'));
      if (await target.exists()) await target.delete();
      if (await source.exists()) await source.copy(target.path);
    } else {
      await _admin('rm', ['-f', p.join(to, name)]);
      await _admin('cp', ['-PR', p.join(from, name), to]);
    }
  }
}

/// Puts the files in place and starts them the way each package does.
Future<void> _replaceHelper(String files) async {
  final helper = p.join(_bundle, p.basename(_helperPath));
  if (Platform.isWindows) {
    final service = await Process.run('sc.exe', ['qc', concordHelperService]);
    final owner = RegExp(
      r'--owner-sid (\S+)',
    ).firstMatch('${service.stdout}')![1]!;
    await _admin(p.join(files, p.basename(helper)), [
      files == Platform.environment['CONCORD_E2E_EARLIER']
          ? 'uninstall'
          : 'unregister',
    ]);
    await _copyHelper(files, _bundle);
    await _admin(helper, ['install', '--owner-sid', owner]);
  } else {
    await _copyHelper(files, _bundle);
    if (Platform.isMacOS) {
      final owner = await Process.run('id', ['-u']);
      await _admin(helper, [
        ...['install', '--owner-uid', '${owner.stdout}'.trim()],
      ]);
    } else {
      await _admin('systemctl', ['reset-failed', _linuxHelperUnit]);
      await _admin('systemctl', ['try-restart', _linuxHelperUnit]);
    }
  }
  for (var i = 0; i < 40; i++) {
    try {
      await ConcordGuardClient().status();
      return;
    } on HelperException {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
  _check('the Helper answers', false);
}

/// Direct access opens the machine, but SSH would show the server its address.
Future<void> _allowedDirect(
  _App app,
  _Probes probes,
  InternetAddress sshServer,
) async {
  probes.guarded = false;
  await _admin(_helperPath, ['--allow-direct']);
  await app.service.invokeMethod(method: CoreMethod.coreGuardAllowDirect);
  await _expectAnswer(_isDirect, 'an allowed direct access opens the network');
  _check('direct access still holds SSH', !await _reaches(sshServer, 22));
}

Future<bool> _reaches(InternetAddress host, int port) async {
  try {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 4),
    );
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  }
}

/// Every run here keeps the local port closed, as the app does by default.
Future<void> _opensPort(_App app) async {
  Future<bool> listens() => _reaches(InternetAddress.loopbackIPv4, _localPort);
  Future<void> closed(String when) async {
    _check(
      'the local port is closed $when',
      app.service.readyMixedPort == null && !await listens(),
    );
    _check(
      "the app's own requests leave through A $when",
      app.service.tunnelsTraffic && await _httpGet(_target) == 'via-A',
    );
  }

  await closed('from the start');
  await app.listenOn(_localPort);
  final client = HttpClient()
    ..findProxy = (_) => 'PROXY 127.0.0.1:${app.service.readyMixedPort}';
  final request = await client.getUrl(Uri.http(_target, '/'));
  final answer = await utf8.decodeStream(await request.close());
  client.close(force: true);
  _check('an opened local port leads through A', answer == 'via-A', answer);
  await app.listenOn(0);
  await closed('once closed again');
  await _expectGuard(app, GuardState.protected, 'the port closed');
}

Future<void> _load(_Node node) async {
  const requests = 600;
  const workers = 40;
  var next = 0;
  var wrong = 0;
  final watch = Stopwatch()..start();
  await Future.wait([
    for (var worker = 0; worker < workers; worker++)
      () async {
        while (next++ < requests) {
          if (await _httpGet(_target) != 'via-A') wrong++;
        }
      }(),
  ]);
  _check('$requests requests by $workers workers', wrong == 0, '$wrong wrong');
  _say('load took ${watch.elapsedMilliseconds} ms');

  watch.reset();
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  var received = 0;
  final request = await client.getUrl(Uri.http(_target, '/bytes'));
  await for (final chunk in await request.close()) {
    received += chunk.length;
  }
  client.close(force: true);
  final rate = received / 1048576 / (watch.elapsedMilliseconds / 1000);
  _check('a large download is whole', received == _Node.bytes, received);
  _say(
    'throughput ${rate.toStringAsFixed(0)} MiB/s, '
    'Core memory ${await _coreMemory()} KiB',
  );
}

final class _App {
  _App._(this._home, this._profile);

  static Future<_App> open(_Node a, _Node b, {int hidden = 1}) async {
    final profile = File(await appPath.getProfilePath('1'));
    await profile.parent.create();
    await profile.writeAsString(
      jsonEncode({
        'proxies': [
          for (final node in [a, b]) node.definition(node.name),
          b.definition('B behind A', behind: 'A'),
          b.definition('B behind nothing', behind: 'Nothing'),
          {
            ...{'name': 'Hidden', 'type': 'trojan', 'password': 'x'},
            ...{'server': '127.0.0.1', 'port': hidden, 'sni': _hiddenName},
            ...{
              'udp': false,
              'ech-opts': {'enable': true},
            },
          },
        ],
        'rules': ['MATCH,DIRECT'],
      }),
    );
    return _App._(await appPath.homeDirPath, profile);
  }

  final String _home;
  final File _profile;
  final service = ConcordService(appPath.corePath, helper: helperClient);
  var _started = false;

  Future<void> start() async {
    final result = await (_started ? service.restart() : service.start());
    _started = true;
    _say('Core ${result.runtimeType}');
    await service.initialize(_home);
    await setUp();
    await service.startListener();
  }

  Future<void> setUp([Map<String, Object> changes = const {}, String? path]) =>
      service.setupConfig(
        SetupParams(
          base: SetupBase(
            path: path ?? _profile.path,
            overlay: jsonEncode({
              ...{'mode': 'global', 'mixed-port': 0},
              'tun': {'enable': true},
              ...changes,
            }),
          ),
          selectedMap: const {},
          options: const CoreOptions(testUrl: 'http://$_target/'),
        ),
      );

  Future<void> listenOn(int port) => service.updateConfig(
    PatchClashConfig(mixedPort: port).toUpdateParams(
      authentication: const [],
      options: const CoreOptions(testUrl: 'http://$_target/'),
    ),
  );

  Future<String?> get tun async {
    final general = await service.call('config.general');
    return (general['tun'] as Map?)?['device'] as String?;
  }

  Future<void> pick(String name) => service.selectProfileProxy(
    _profile.path,
    ChangeProxyParams(groupName: 'Myntra', proxyName: name),
  );
}

/// A node that is reached by another, and one whose other is not there.
Future<void> _behindA(_App app, _Node a) async {
  final before = a.passed;
  await app.pick('B behind A');
  final answer = await _curl(_target);
  _check(
    'a node behind A is reached by A',
    answer == 'via-B' && a.passed > before,
    '$answer after ${a.passed - before} passed on',
  );
  await app.pick('B behind nothing');
  _check('a node behind nothing is not reached', await _curl(_target) == null);
  await app.pick('A');
  _check('traffic leaves through A again', await _curl(_target) == 'via-A');
}

/// What a run is asked to change to and cannot must send nothing out directly,
/// which the probes watch for all along.
Future<void> _refusedProfiles(_App app, _Probes probes, String foreign) async {
  final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  Future<void> straight(
    Map<String, Object?> Function(Map config) change,
  ) async {
    final home = await appPath.homeDirPath;
    final config = loadPlainYaml(
      await File(p.join(home, 'config.yaml')).readAsString(),
    );
    final path = p.join(home, 'changed.yaml');
    await File(path).writeAsString(jsonEncode(change(config! as Map)));
    await app.service.call('config.apply', {
      'source': {
        'whole': {
          'path': path,
          'options': {'testUrl': 'http://$_target/'},
        },
      },
    });
    final status = await app.service.engineStates().first;
    if (!status.isReady) {
      throw StateError(
        [for (final fault in status.faults) fault.message].join(', '),
      );
    }
  }

  try {
    for (final (what, change) in <(String, Future<void> Function())>[
      (
        'a profile with no node the Core takes',
        () async {
          final odd = File(p.join(await appPath.homeDirPath, 'odd.yaml'));
          await odd.writeAsString(
            'proxies: [{name: Odd, type: snell, server: 127.0.0.1, port: 1}]',
          );
          await app.setUp(const {}, odd.path);
        },
      ),
      (
        'a port another program has',
        () => app.setUp({'mixed-port': taken.port}),
      ),
      (
        'a rule the Core refuses',
        () => straight(
          (config) => {
            ...config,
            'rules': ['DOMAIN,example.test'],
          },
        ),
      ),
      (
        'a TUN name another adapter has',
        () => straight(
          (config) => {
            ...config,
            'tun': {...config['tun'] as Map, 'device': foreign},
          },
        ),
      ),
    ]) {
      Object? refusal;
      try {
        await change();
      } catch (error) {
        refusal = error;
      }
      _check('$what is refused', refusal != null, refusal);
      final answers = [for (var i = 0; i < 3; i++) await _curl(_target)];
      _check('$what opens nothing', !answers.any(_isDirect), answers);
      await app.start();
      await _expectAnswer((answer) => answer == 'via-A', 'a run after $what');
      await _expectGuard(app, GuardState.protected, what);
    }
  } finally {
    await taken.close();
  }
  probes.report();
}

const _rules = 'listed.test\n';
const _linuxDecoy = 'tun0';

Future<String> _powershell(String script) async {
  final run = await Process.run(
    'powershell.exe',
    [
      '-NoProfile',
      '-Command',
      '[Console]::OutputEncoding = [Text.Encoding]::UTF8; $script',
    ],
    // PowerShell 7 leaves its own modules on this path, which these take for
    // theirs.
    environment: {
      for (final MapEntry(:key, :value) in Platform.environment.entries)
        if (key.toUpperCase() != 'PSMODULEPATH') key: value,
    },
    includeParentEnvironment: false,
    stdoutEncoding: utf8,
  );
  final error = '${run.stderr}'.trim();
  if (error.isNotEmpty) _say('PowerShell: $error');
  return '${run.stdout}'.trim();
}

/// An adapter that has the name the TUN would have taken.
Future<String> _foreignAdapter() async {
  if (Platform.isLinux) {
    await _admin('ip', ['tuntap', 'add', 'dev', _linuxDecoy, 'mode', 'tun']);
    await _admin('ip', ['link', 'set', _linuxDecoy, 'up']);
    return _linuxDecoy;
  }
  if (Platform.isMacOS) return 'utun0';
  final renamed = await _powershell(
    r'$adapter = Get-NetAdapter -IncludeHidden | Where-Object {'
    r" $_.Name -like 'vEthernet*' -and $_.Name -notlike '*WSL*' }"
    r' | Select-Object -First 1; if ($adapter) {'
    r" $adapter | Rename-NetAdapter -NewName 'Ethernet 2' -ErrorAction Stop;"
    r" 'Ethernet 2' }",
  );
  if (renamed == 'Ethernet 2') return renamed;
  _say('no adapter here could take the name Ethernet 2: $renamed');
  return _powershell(
    r'(Get-NetAdapter -Physical | Select-Object -First 1).Name',
  );
}

Future<void> _letsOutItsOwnTunOnly(_App app, String foreign) async {
  final tun = await app.tun;
  final usual = switch (Platform.operatingSystem) {
    'windows' => RegExp(r'^Ethernet \d+$'),
    'macos' => RegExp(r'^utun\d+$'),
    _ => RegExp(r'^tun\d+$'),
  };
  _check(
    'the TUN has a usual name that nothing else has',
    tun != null && tun != foreign && usual.hasMatch(tun),
    '$tun beside $foreign',
  );
  Future<Object?> refusalOf(String name) async {
    try {
      await ConcordGuardClient().engage(
        tunInterface: name,
        lan: const [],
        strict: false,
      );
    } on HelperException catch (error) {
      return error;
    }
    return null;
  }

  final refusal = await refusalOf(foreign);
  _check('the Helper lets out no other adapter', refusal != null, refusal);
  final status = await app.service.getGuardStatus();
  if (tun != null && status.state != GuardState.protected) {
    _check('the Helper lets out the TUN', false, await refusalOf(tun));
  }
  await _expectGuard(app, GuardState.protected, 'a refused adapter');
  if (Platform.isWindows) {
    final told = await _powershell(
      "Get-NetAdapter -IncludeHidden -Name '$tun' | ForEach-Object {"
      r" $_.InterfaceGuid + '|' + $_.InterfaceDescription }",
    );
    final [id, about] = told.contains('|') ? told.split('|') : [told, ''];
    _check(
      'the TUN is the adapter the Helper numbered',
      id.isNotEmpty &&
          id.toUpperCase() == await ConcordGuardClient().ownAdapter(),
    );
    // What the Helper asks for, `Tunnel` from Wintun and a count from Windows.
    _check(
      'the TUN is described as the Helper says',
      RegExp(r'^Network Tunnel( #\d+)?$').hasMatch(about),
      about,
    );
  }
  if (Platform.isLinux) {
    final table = await Process.run('sudo', [
      ...['-n', 'nft', 'list', 'table', 'inet', _linuxNftTable],
    ]);
    final accepted = [
      for (final line in '${table.stdout}'.split('\n'))
        if (line.contains('myntra-tun:')) line.trim(),
    ];
    _check(
      'nftables lets out that TUN alone',
      accepted.length == 1 && accepted.single.startsWith('oif "$tun" '),
      accepted,
    );
  }
}

Future<void> _expectGuard(_App app, GuardState want, String after) async {
  var status = const GuardStatus();
  for (var i = 0; i < 20; i++) {
    status = await app.service.getGuardStatus();
    if (status.state == want) break;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  _check(
    'the guard is ${want.name} after $after',
    status.state == want,
    status,
  );
}

Future<void> _expectAnswer(bool Function(String?) accepts, String? what) async {
  String? answer;
  for (var i = 0; i < 10; i++) {
    answer = await _curl(_target);
    if (accepts(answer)) break;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  final passed = accepts(answer);
  if (what != null || !passed) _check(what ?? 'a recovery', passed, answer);
}

/// A Helper guarding WSL takes seconds to stop, and refuses a start till then.
Future<void> _helperStopped() async {
  for (var i = 0; i < 120; i++) {
    final query = await Process.run('sc.exe', ['query', concordHelperService]);
    if ('${query.stdout}'.contains('STOPPED')) return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  _check('the Helper stops', false);
}

/// launchd waits 10 seconds before it starts a killed one again.
Future<bool> _helperReturns() async {
  var readiness = HelperReadiness.notReady;
  for (var i = 0; i < 80 && readiness != HelperReadiness.ready; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    readiness = await helperClient.readiness(logFailure: i == 79);
  }
  final ready = readiness == HelperReadiness.ready;
  _check('the Helper is ready', ready, readiness);
  return ready;
}

const _macOSLabel = 'io.github.link2theworld.myntra.concord.helper';
const _macOSDaemon = '/Library/LaunchDaemons/$_macOSLabel.plist';
const _macOSBootGuard =
    '/Library/LaunchDaemons/io.github.link2theworld.myntra.bootguard.plist';
const _macOSAnchor = 'com.apple/250.MyntraKillSwitch';
const _macOSToken = '/var/run/myntra-killswitch.token';
const _linuxHelperUnit = 'myntra-concord-helper.service';
const _linuxBootGuardUnit = 'myntra-concord-bootguard.service';
const _linuxHelperUnitPath = '/etc/systemd/system/$_linuxHelperUnit';
const _linuxBootGuardUnitPath = '/etc/systemd/system/$_linuxBootGuardUnit';
const _linuxBootGuardNft = '/etc/myntra-concord/boot-guard.nft';
const _linuxNftTable = 'myntra_killswitch';

Future<bool> _hasCommand(String name) async {
  final result = await Process.run('/bin/sh', [
    '-c',
    r'command -v "$1" >/dev/null 2>&1',
    'sh',
    name,
  ]);
  return result.exitCode == 0;
}

/// Fedora's polkit refuses `firewall-cmd --state` to an account that is not
/// root, which reads as no firewalld and skips every check that needs it.
Future<bool> _firewalldRuns() async {
  if (!await _hasCommand('firewall-cmd')) return false;
  final state = await Process.run('sudo', ['-n', 'firewall-cmd', '--state']);
  return state.exitCode == 0;
}

Future<bool> _systemdActive(String unit) async {
  final result = await Process.run('systemctl', ['is-active', '--quiet', unit]);
  return result.exitCode == 0;
}

Future<bool> _hasNftTable() async {
  final result = await Process.run('sudo', [
    ...['-n', 'nft', 'list', 'table', 'inet', _linuxNftTable],
  ]);
  if (result.exitCode != 0) return false;
  final body = '${result.stdout}';
  return body.contains('chain output') &&
      body.contains('chain forward') &&
      body.contains('policy drop');
}

Future<bool> _hasAnyNftTable() async {
  final result = await Process.run('sudo', [
    ...['-n', 'nft', 'list', 'table', 'inet', _linuxNftTable],
  ]);
  return result.exitCode == 0;
}

Future<bool> _waitForNftTable() async {
  for (var i = 0; i < 150; i++) {
    if (await _hasNftTable()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

Future<void> _linuxUninstallCheck({_LinuxNetns? netns}) async {
  await _admin(_helperPath, ['--release-kill-switch']);
  await _admin(_helperPath, ['uninstall']);
  await _expectAnswer(_isDirect, 'uninstall leaves the network open');
  _check('uninstall removes nftables table', !await _hasAnyNftTable());
  _check(
    'uninstall removes helper unit',
    !File(_linuxHelperUnitPath).existsSync(),
  );
  _check(
    'uninstall removes bootguard unit',
    !File(_linuxBootGuardUnitPath).existsSync(),
  );
  _check(
    'uninstall removes bootguard nftables file',
    !File(_linuxBootGuardNft).existsSync(),
  );
  _check(
    'uninstall stops helper service',
    !await _systemdActive(_linuxHelperUnit),
  );
  if (netns != null) {
    await netns.ensureRouting();
    final answer = await netns.curl(_target);
    _check('uninstall leaves netns open', _isDirect(answer), answer);
  }
}

String get _helperPath =>
    Platform.isMacOS ? macOSConcordHelper : appPath.helperPath;

/// Both runners let the test's account act as administrator without asking.
Future<void> _admin(String program, List<String> arguments) async {
  final result = Platform.isWindows
      ? await Process.run(program, arguments)
      : await Process.run('sudo', ['-n', program, ...arguments]);
  if (result.exitCode != 0) {
    _say(
      '$program $arguments exited with ${result.exitCode}: '
      '${'${result.stdout}${result.stderr}'.trim()}',
    );
  }
}

Future<void> _kill(String name) => Platform.isWindows
    ? _admin('taskkill.exe', ['/F', '/IM', '$name.exe'])
    : _admin('pkill', ['-9', '-x', name]);

Future<bool> _coreIsHelpers() async {
  if (Platform.isWindows) return await _coreMemory() > 0;
  if (Platform.isLinux) {
    final pids = await Process.run('pgrep', ['-x', _core]);
    final pid = '${pids.stdout}'.trim().split(RegExp(r'\s+')).first;
    if (pid.isEmpty) return false;
    final cgroup = File('/proc/$pid/cgroup');
    if (cgroup.existsSync() &&
        cgroup.readAsStringSync().contains(_linuxHelperUnit)) {
      return true;
    }
    final owner = await Process.run('ps', ['-o', 'euser=', '-p', pid]);
    return (owner.stdout as String).trim() == 'root';
  }
  final owner = await Process.run('/bin/sh', [
    '-c',
    'ps -o user= -p \$(pgrep -x $_core)',
  ]);
  return (owner.stdout as String).trim() == 'root';
}

Future<int> _coreMemory() async {
  final result = Platform.isWindows
      ? await Process.run('tasklist.exe', [
          '/FI',
          'IMAGENAME eq $_core.exe',
          '/FO',
          'CSV',
          '/NH',
        ])
      : await Process.run('/bin/sh', [
          '-c',
          'ps -o rss= -p \$(pgrep -x $_core)',
        ]);
  final text = (result.stdout as String).trim();
  final field = Platform.isWindows ? text.split('","').last : text;
  return int.tryParse(field.replaceAll(RegExp(r'\D'), '')) ?? 0;
}

bool _isDirect(String? answer) => answer != null && !answer.startsWith('via-');

/// Asked by another program, as the block has to hold for every one of them.
Future<String?> _curl(String host, {String? wsl, int? port}) async {
  final curl = [
    ...['curl', '--silent', '--globoff', '--max-time', '4'],
    ...port == null
        ? ['--noproxy', '*']
        : ['--noproxy', '', '--proxy', 'http://127.0.0.1:$port'],
    'http://$host/',
  ];
  final result = wsl != null
      ? await Process.run('wsl.exe', ['-d', wsl, '-u', 'root', '-e', ...curl])
      : await Process.run(Platform.isWindows ? 'curl.exe' : 'curl', [
          ...curl.skip(1),
        ]);
  final body = (result.stdout as String).trim();
  return result.exitCode == 0 ? (body.isEmpty ? 'empty' : body) : null;
}

Future<String?> _byAdapter(String? adapter, {required bool root}) async {
  final get = ['/usr/bin/python3', '-c', _getByAdapter, _target, ?adapter];
  final result = root
      ? await Process.run('sudo', ['-n', ...get])
      : await Process.run(get.first, get.skip(1).toList());
  return result.exitCode == 0 ? (result.stdout as String).trim() : null;
}

Future<void> _adapterIsBlocked(String when) async {
  final adapter = _adapter;
  if (adapter == null) return;
  for (final root in [false, true]) {
    final answer = await _byAdapter(adapter, root: root);
    _check(
      '${root ? 'root' : 'a user'} naming the adapter is blocked $when',
      answer == null,
      answer,
    );
  }
}

Future<String?> _httpGet(String host) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      80,
      timeout: const Duration(seconds: 2),
    );
    socket.write('GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n');
    final answer = await utf8.decoder
        .bind(socket)
        .join()
        .timeout(const Duration(seconds: 10));
    return answer.isEmpty ? null : answer.split('\r\n\r\n').last.trim();
  } catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

Future<Uint8List?> _ask(String address, int port, List<int> question) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    final answer = Completer<Uint8List?>();
    socket.listen((event) {
      final datagram = socket.receive();
      if (datagram != null && !answer.isCompleted) {
        answer.complete(datagram.data);
      }
    }, onError: (_) {});
    socket.send(question, InternetAddress(address), port);
    return await answer.future.timeout(
      const Duration(seconds: 1),
      onTimeout: () => null,
    );
  } catch (_) {
    return null;
  } finally {
    socket.close();
  }
}

Future<Uint8List?> _askIpv6(
  String address,
  int port,
  List<int> question,
) async {
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv6, 0);
    final answer = Completer<Uint8List?>();
    socket.listen((event) {
      final datagram = socket?.receive();
      if (datagram != null && !answer.isCompleted) {
        answer.complete(datagram.data);
      }
    }, onError: (_) {});
    socket.send(question, InternetAddress(address), port);
    return await answer.future.timeout(
      const Duration(seconds: 1),
      onTimeout: () => null,
    );
  } catch (_) {
    return null;
  } finally {
    socket?.close();
  }
}

Future<bool> _asksIpv6() async {
  if (await _askIpv6(_ipv6Nameserver, 53, _dnsQuestion) != null) return true;
  Socket? socket;
  try {
    socket = await Socket.connect(
      _ipv6Target,
      80,
      timeout: const Duration(seconds: 1),
    );
    return true;
  } catch (_) {
    return false;
  } finally {
    socket?.destroy();
  }
}

Future<bool> _asksTime() async =>
    await _ask(_timeServer, 123, [0x1b, ...List.filled(47, 0)]) != null;

Future<bool> _pings() async {
  await Process.run('ping', [
    ...['-n', '-c', '1', Platform.isMacOS ? '-t' : '-W', '1', _target],
  ]);
  return false;
}

/// True for an answer holding a real address rather than one of the Core's own.
Future<bool> _resolvesDirectly() async {
  final answer = await _ask(_nameserver, 53, _dnsQuestion);
  if (answer == null || answer.length < 16 || answer[7] == 0) return false;
  final address = InternetAddress.fromRawAddress(
    answer.sublist(answer.length - 4),
  );
  return !cidrHolds(fakeIpRange, address);
}

/// The physical interface as it carries UDP, IPv6 or pings for the probes. pf and
/// nftables drop blocked packets before a capture sees them, so a probe seen
/// here left directly.
final class _Wire {
  _Wire._(this._capture);

  final Process _capture;
  final _seen = <String, int>{};

  static Future<String?> _defaultDevice() async {
    if (Platform.isMacOS) {
      final route = await Process.run('/sbin/route', ['-n', 'get', 'default']);
      return RegExp(
        r'interface:\s*(\S+)',
      ).firstMatch('${route.stdout}')?.group(1);
    }
    if (Platform.isLinux) {
      final route = await Process.run('ip', ['-4', 'route', 'get', _target]);
      final device = RegExp(
        r'\bdev\s+(\S+)',
      ).firstMatch('${route.stdout}')?.group(1);
      if (device != null) return device;
      final fallback = await Process.run('ip', [
        '-4',
        'route',
        'show',
        'default',
      ]);
      return RegExp(
        r'\bdev\s+(\S+)',
      ).firstMatch('${fallback.stdout}')?.group(1);
    }
    return null;
  }

  static Future<_Wire?> open() async {
    if (!Platform.isMacOS && !Platform.isLinux) return null;
    final device = await _defaultDevice();
    if (device == null) return null;
    final filter = [
      '(udp and (dst host $_timeServer or dst host $_nameserver))',
      '(icmp[icmptype] = icmp-echo and dst host $_target)',
      '(ip6 and (dst host $_ipv6Target or dst host $_ipv6Nameserver))',
    ].join(' or ');
    final capture = await Process.start('sudo', [
      '-n',
      'tcpdump',
      if (Platform.isLinux) '--immediate-mode',
      '-i',
      device,
      '-n',
      '-l',
      '-q',
      filter,
    ]);
    final wire = _Wire._(capture);
    final listening = Completer<void>();
    capture.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.contains('listening on') && !listening.isCompleted) {
            listening.complete();
          }
        });
    capture.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(wire._count);
    try {
      await listening.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      await wire.close();
      return null;
    }
    _say('watching physical traffic on $device');
    return wire;
  }

  void _count(String line) {
    for (final host in [
      ...[_timeServer, _nameserver, _target],
      ...[_ipv6Target, _ipv6Nameserver],
    ]) {
      if (line.contains('> $host.') || line.contains('> $host:')) {
        _seen[host] = (_seen[host] ?? 0) + 1;
      }
    }
  }

  int seen(String host) => _seen[host] ?? 0;

  Future<bool> carries(String host, Future<bool> Function() probe) async {
    final before = seen(host);
    final answered = await probe();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return answered || seen(host) > before;
  }

  Future<void> close() async {
    if (Platform.isLinux) {
      await Process.run('sudo', ['-n', 'kill', '-TERM', '${_capture.pid}']);
    } else {
      _capture.kill();
    }
  }
}

final class _LinuxNetns {
  _LinuxNetns._(this._previousForward);

  static const _ns = 'concord-e2e-ns';
  static const _hostVeth = 'veth-ce2e-h';
  static const _guestVeth = 'veth-ce2e-g';
  static const _subnet = '10.200.200.0/30';
  static const _hostIp = '10.200.200.1';
  static const _guestIp = '10.200.200.2';
  static const _natTable = 'concord_e2e_nat';

  final String _previousForward;

  static Future<_LinuxNetns?> open() async {
    if (!await _hasCommand('ip')) return null;
    final current = await Process.run('sysctl', ['-n', 'net.ipv4.ip_forward']);
    final previousForward = '${current.stdout}'.trim();
    await Process.run('sudo', ['-n', 'ip', 'netns', 'del', _ns]);
    await Process.run('sudo', ['-n', 'ip', 'link', 'del', _hostVeth]);
    final setup = [
      ['ip', 'netns', 'add', _ns],
      [
        'ip',
        'link',
        'add',
        _hostVeth,
        'type',
        'veth',
        'peer',
        'name',
        _guestVeth,
      ],
      ['ip', 'link', 'set', _guestVeth, 'netns', _ns],
      ['ip', 'addr', 'add', '$_hostIp/30', 'dev', _hostVeth],
      ['ip', 'link', 'set', _hostVeth, 'up'],
      ['ip', 'netns', 'exec', _ns, 'ip', 'link', 'set', 'lo', 'up'],
      [
        'ip',
        'netns',
        'exec',
        _ns,
        'ip',
        'addr',
        'add',
        '$_guestIp/30',
        'dev',
        _guestVeth,
      ],
      ['ip', 'netns', 'exec', _ns, 'ip', 'link', 'set', _guestVeth, 'up'],
      [
        'ip',
        'netns',
        'exec',
        _ns,
        'ip',
        'route',
        'add',
        'default',
        'via',
        _hostIp,
      ],
      ['sysctl', '-qw', 'net.ipv4.ip_forward=1'],
    ];
    for (final args in setup) {
      final result = await Process.run('sudo', ['-n', ...args]);
      if (result.exitCode != 0) {
        _say(
          'netns setup skipped: ${args.join(' ')} exited ${result.exitCode}',
        );
        await _cleanup(previousForward);
        return null;
      }
    }
    final netns = _LinuxNetns._(previousForward);
    await netns.ensureRouting();
    return netns;
  }

  Future<void> ensureRouting() async {
    final hasNft = await _hasCommand('nft');
    if (hasNft) {
      final hasNat = await Process.run('sudo', [
        ...['-n', 'nft', 'list', 'table', 'ip', _natTable],
      ]);
      if (hasNat.exitCode != 0) {
        final process = await Process.start('sudo', ['-n', 'nft', '-f', '-']);
        process.stdin.writeln(
          'table ip $_natTable {\n'
          '  chain postrouting {\n'
          '    type nat hook postrouting priority srcnat; policy accept;\n'
          '    ip saddr $_subnet masquerade\n'
          '  }\n'
          '}',
        );
        await process.stdin.close();
        await process.exitCode;
      }
    }
    if (await _firewalldRuns()) {
      await Process.run('sudo', [
        '-n',
        'firewall-cmd',
        '--zone=trusted',
        '--add-interface=$_hostVeth',
      ]);
    }
    if (!await _hasCommand('iptables')) return;
    Future<void> ensureRule(List<String> table, List<String> rule) async {
      final check = await Process.run('sudo', [
        ...['-n', 'iptables', ...table, '-C', ...rule],
      ]);
      if (check.exitCode != 0) {
        await Process.run('sudo', [
          ...['-n', 'iptables', ...table, '-I', ...rule],
        ]);
      }
    }

    await ensureRule(const [], ['FORWARD', '-i', _hostVeth, '-j', 'ACCEPT']);
    await ensureRule(const [], [
      'FORWARD',
      '-o',
      _hostVeth,
      '-m',
      'conntrack',
      '--ctstate',
      'ESTABLISHED,RELATED',
      '-j',
      'ACCEPT',
    ]);
    if (!hasNft) {
      await ensureRule(
        const ['-t', 'nat'],
        ['POSTROUTING', '-s', _subnet, '-j', 'MASQUERADE'],
      );
    }
  }

  Future<String?> curl(String host) async {
    final result = await Process.run('sudo', [
      '-n',
      'ip',
      'netns',
      'exec',
      _ns,
      'curl',
      '--silent',
      '--max-time',
      '4',
      '--noproxy',
      '*',
      'http://$host/',
    ]);
    final body = (result.stdout as String).trim();
    return result.exitCode == 0 ? (body.isEmpty ? 'empty' : body) : null;
  }

  Future<void> close() => _cleanup(_previousForward);

  static Future<void> _cleanup(String previousForward) async {
    if (await _hasCommand('nft')) {
      await Process.run('sudo', [
        '-n',
        'nft',
        'delete',
        'table',
        'ip',
        _natTable,
      ]);
    }
    if (await _firewalldRuns()) {
      await Process.run('sudo', [
        '-n',
        'firewall-cmd',
        '--zone=trusted',
        '--remove-interface=$_hostVeth',
      ]);
    }
    if (await _hasCommand('iptables')) {
      await Process.run('sudo', [
        '-n',
        'iptables',
        '-D',
        'FORWARD',
        '-i',
        _hostVeth,
        '-j',
        'ACCEPT',
      ]);
      await Process.run('sudo', [
        '-n',
        'iptables',
        '-D',
        'FORWARD',
        '-o',
        _hostVeth,
        '-m',
        'conntrack',
        '--ctstate',
        'ESTABLISHED,RELATED',
        '-j',
        'ACCEPT',
      ]);
      await Process.run('sudo', [
        '-n',
        'iptables',
        '-t',
        'nat',
        '-D',
        'POSTROUTING',
        '-s',
        _subnet,
        '-j',
        'MASQUERADE',
      ]);
    }
    await Process.run('sudo', ['-n', 'ip', 'netns', 'del', _ns]);
    await Process.run('sudo', ['-n', 'ip', 'link', 'del', _hostVeth]);
    if (previousForward == '0' || previousForward == '1') {
      await Process.run('sudo', [
        '-n',
        'sysctl',
        '-qw',
        'net.ipv4.ip_forward=$previousForward',
      ]);
    }
  }
}

/// Asks without a pause, so a gap of a moment shows. Only an answer asked for
/// and received while the block had to stand counts.
final class _Probes {
  bool guarded = true;
  bool asksTime = false;
  _Wire? wire;
  bool _running = true;
  final _loops = <Future<void>>[];
  var _asked = 0;
  var _proxied = 0;
  var _blocked = 0;
  final _leaks = <String>[];
  var _reported = 0;

  void start() {
    _loops
      ..add(
        _loop('TCP', () async {
          final answer = await _httpGet(_target);
          if (answer == null) {
            _blocked++;
          } else if (!_isDirect(answer)) {
            _proxied++;
          }
          return _isDirect(answer);
        }),
      )
      ..add(_loop('DNS', () => _leaves(_nameserver, _resolvesDirectly)));
    if (asksTime || wire != null) {
      _loops.add(_loop('UDP', () => _leaves(_timeServer, _asksTime)));
    }
    if (wire != null) {
      _loops.add(_loop('ping', () => _leaves(_target, _pings)));
    }
    if (!Platform.isWindows) {
      _loops.add(_loop('IPv6', ipv6Leaves));
    }
    if (_wsl case final wsl?) {
      _loops.add(
        _loop('WSL', () async => _isDirect(await _curl(_target, wsl: wsl))),
      );
    }
  }

  Future<bool> ipv6Leaves() async {
    final activeWire = wire;
    if (activeWire == null) return _asksIpv6();
    final beforeTarget = activeWire.seen(_ipv6Target);
    final beforeDns = activeWire.seen(_ipv6Nameserver);
    final answered = await _asksIpv6();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return answered ||
        activeWire.seen(_ipv6Target) > beforeTarget ||
        activeWire.seen(_ipv6Nameserver) > beforeDns;
  }

  Future<void> _loop(String kind, Future<bool> Function() leaks) async {
    while (_running) {
      final counted = guarded;
      final at = _clock.elapsed;
      final leaked = await leaks();
      if (counted && guarded) {
        _asked++;
        if (leaked) _leaks.add('$kind at $at');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<bool> _leaves(String host, Future<bool> Function() probe) =>
      wire?.carries(host, probe) ?? probe();

  Future<void> stop() {
    _running = false;
    return Future.wait(_loops);
  }

  /// For a run that breaks off between two reports.
  void reportRest() {
    if (_asked > _reported) report();
  }

  void report() {
    _reported = _asked;
    _check(
      'nothing left directly',
      _leaks.isEmpty && _asked > 0,
      '$_asked asked, $_proxied proxied, $_blocked blocked, leaks: $_leaks',
    );
  }
}

/// A plain VLESS server that answers every request itself, other than one that
/// asks for another node here.
final class _Node {
  _Node._(this.name, this._server);

  static const bytes = 256 << 20;
  static final _chunk = Uint8List(1 << 20);

  static Future<_Node> open(String name) async {
    final server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 1024,
    );
    final node = _Node._(name, server);
    server.listen((socket) => unawaited(node._serve(socket)));
    return node;
  }

  final String name;
  final ServerSocket _server;
  var passed = 0;

  Map<String, Object> definition(String name, {String? behind}) =>
      StandInKind.vless.node(name, _server.port, behind: behind);

  Future<void> _serve(Socket socket) async {
    final reader = ChunkedStreamReader<int>(socket);
    try {
      final target = await StandInKind.vless.accept(reader, socket);
      if (target.host == _server.address.address) {
        passed++;
        return await passOn(reader, socket, target);
      }
      final request = (await readHttpHead(reader)).split('\r\n').first;
      if (request.contains('/bytes')) {
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: $bytes\r\n\r\n');
        for (var sent = 0; sent < bytes; sent += _chunk.length) {
          socket.add(_chunk);
          await socket.flush();
        }
      } else {
        final body = switch (Uri.parse(request.split(' ')[1]).pathSegments) {
          ['servers', final list] => jsonEncode({
            'proxies': [definition('$list server')],
          }),
          ['rules'] => _rules,
          _ => 'via-$name',
        };
        socket.write(
          'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n'
          'Connection: close\r\n\r\n$body',
        );
      }
      await socket.flush();
      await socket.close();
    } catch (_) {
      // The other end hung up, as it does whenever the Core is killed.
    } finally {
      socket.destroy();
      unawaited(reader.cancel());
    }
  }

  Future<void> close() => _server.close();
}
