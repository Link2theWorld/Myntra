import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

const _back = Duration(seconds: 25);
const _shiftClock =
    'from time import *; '
    'shift = lambda by: clock_settime(CLOCK_REALTIME, time() + by); shift';

/// Changes the network under a run. Whether it carries meanwhile is not asked,
/// as the exam's servers are on this machine; that it comes back is.
Future<void> _change(
  Exam<CoreDrive> exam, {
  required Future<void> Function() change,
  required Future<void> Function() undo,
  bool adapterToo = false,
}) async {
  await exam.connect();
  exam
    ..maxDown = _back
    ..phase(Duty.held, carries: false);
  try {
    await change();
    await exam.rest(3000);
  } finally {
    await undo();
  }
  if (adapterToo) {
    await exam.captureAnew();
    await Machine.renewIpv6(exam.adapter);
  }
  exam.phase(Duty.held);
  await exam.answers('via-A', within: _back);
  exam.check('之后还显示已保护', await exam.claims(Claim.protected));
}

Future<void> adapterDown(Exam<CoreDrive> exam) {
  final name = exam.adapter.name;
  Future<void> turn({required bool on}) => Platform.isWindows
      ? Machine.powershell(
          "${on ? 'Enable' : 'Disable'}-NetAdapter -Name '$name' "
          '-Confirm:\$false',
        )
      : Machine.admin('ifconfig', [name, on ? 'up' : 'down']);
  return _change(
    exam,
    change: () => turn(on: false),
    undo: () => turn(on: true),
    adapterToo: true,
  );
}

Future<void> addressChange(Exam<CoreDrive> exam) => _change(
  exam,
  change: () => Platform.isWindows
      ? Machine.run('ipconfig.exe', ['/renew'])
      : Machine.admin('ipconfig', ['set', exam.adapter.name, 'DHCP']),
  undo: () async {},
);

Future<void> dnsChanged(Exam<CoreDrive> exam) async {
  if (Platform.isWindows) {
    final set =
        'Set-DnsClientServerAddress -InterfaceIndex ${exam.adapter.index}';
    return _change(
      exam,
      change: () => Machine.powershell('$set -ServerAddresses 9.9.9.9'),
      undo: () => Machine.powershell('$set -ResetServerAddresses'),
    );
  }
  final services = await Machine.run('networksetup', [
    '-listnetworkserviceorder',
  ]);
  final service = RegExp(
    r'\(\d+\) (.+)\n\(.*Device: ' + exam.adapter.name + r'\)',
  ).firstMatch(services)![1]!;
  Future<void> set(String server) =>
      Machine.admin('networksetup', ['-setdnsservers', service, server]);
  return _change(exam, change: () => set('9.9.9.9'), undo: () => set('empty'));
}

/// By whole days, so the time of day the capture prints stays right. The date
/// command of macOS would drop what is left of the second.
Future<void> clockJump(Exam<CoreDrive> exam) {
  Future<void> move(int days) => Platform.isWindows
      ? Machine.powershell('Set-Date -Adjust ([TimeSpan]::FromDays($days))')
      : Machine.admin(python, ['-c', '$_shiftClock($days * 86400)']);
  return _change(exam, change: () => move(1), undo: () => move(-1));
}
