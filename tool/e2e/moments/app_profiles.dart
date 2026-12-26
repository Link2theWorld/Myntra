import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

import '../drive/app_drive.dart';
import '../exam/exam.dart';
import '../exam/node.dart';
import '../exam/numbers.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';
import 'heavy_load.dart';

const _unknownNetwork =
    '{name: kcp-node, type: vmess, server: $examServer, port: 8443, '
    'uuid: 00000000-0000-0000-0000-000000000000, alterId: 0, '
    'cipher: auto, network: kcp}';
const _unknownType =
    '{name: new-type, type: trusttunnel, server: $examServer, port: 8443, '
    'username: u, password: p}';

/// Kinds of node this Core does not know, as panels hand them out.
const _unknown = [_unknownNetwork, _unknownType];

Future<void> _withProfile(
  Exam<AppDrive> exam,
  Future<void> Function() moment,
) async {
  try {
    await moment();
  } finally {
    if (exam.drive.started) await exam.release();
    await exam.drive.use(exam.drive.usual);
  }
}

Future<void> _runsOn(Exam<AppDrive> exam, Future<Profile> saved) =>
    _withProfile(exam, () async {
      await exam.drive.use(await saved);
      await exam.connect();
      await exam.rest(1000);
    });

Future<void> mixedProfile(Exam<AppDrive> exam) =>
    _runsOn(exam, exam.drive.save('混着认不出的节点', [exam.a.entry, ..._unknown]));

Future<void> dhcpProfile(Exam<AppDrive> exam) => _runsOn(
  exam,
  exam.drive.save(
    '域名服务器写法不认',
    [exam.a.entry],
    extra:
        "dns: {enable: true, nameserver: ['dhcp://en0', 'https://1.1.1.1/dns-query']}",
  ),
);

/// Replaces a profile a run stands on, with that run on server B.
Future<void> _updated(
  Exam<AppDrive> exam, {
  required List<String> to,
  required bool carries,
}) => _withProfile(exam, () async {
  final drive = exam.drive;
  final profile = await drive.save('会更新的订阅', [exam.a.entry, exam.b.entry]);
  await drive.use(profile);
  await exam.connect();
  await exam.move('B');
  exam.phase(Duty.held, allowed: const {'B'}, carries: carries);
  await drive.saveText(profile.label, AppDrive.profile(to), over: profile);
  final applied = await drive.applied();
  await exam.rest(1500);
  if (!carries) return;
  exam.check('新订阅用上了', applied);
  await exam.answers('via-B');
});

/// Leaving by the server that is left is a change of exit nobody asked for.
Future<void> serverGone(Exam<AppDrive> exam) =>
    _updated(exam, to: [exam.a.entry], carries: false);

Future<void> serverRenamed(Exam<AppDrive> exam) => _updated(
  exam,
  to: [exam.a.entry, exam.b.entry.replaceFirst('name: B', 'name: B 新名字')],
  carries: true,
);

Future<void> switchProfile(Exam<AppDrive> exam) => _withProfile(exam, () async {
  final other = await exam.drive.save('另一个订阅', [exam.b.entry]);
  await exam.connect();
  exam.phase(Duty.held, allowed: const {'A', 'B'});
  await exam.drive.use(other);
  await exam.answers('via-B');
  exam.phase(Duty.held, allowed: const {'B'});
  await exam.rest(1000);
});

/// Only what goes to China may leave directly, and only once somebody asks.
Future<void> switchMode(Exam<AppDrive> exam) async {
  await exam.connect();
  try {
    for (final mode in const [Mode.rule, Mode.global]) {
      exam.drive.mode(mode);
      exam.check('换成 ${mode.name} 用上了', await exam.drive.applied());
      await exam.answers('via-A');
      await exam.rest(1000);
    }
  } finally {
    exam.drive.mode(Mode.global);
  }
}

/// A guarded run leaves by the server picked on Home, save for an address the
/// profile itself sends to another one.
Future<void> editRules(Exam<AppDrive> exam) => _withProfile(exam, () async {
  final drive = exam.drive;
  final servers = [exam.a.entry, exam.b.entry];
  final profile = await drive.save('会改的规则', servers);
  await drive.use(profile);
  await exam.connect();
  exam.phase(Duty.held, allowed: const {'A', 'B'});
  await drive.saveText(
    profile.label,
    AppDrive.profile(
      servers,
      rules: const ['IP-CIDR,$webTarget/32,B,no-resolve'],
    ),
    over: profile,
  );
  exam.check('新规则用上了', await drive.applied());
  await exam.answers('via-B');
});

/// One more server is nothing to a download through another one.
Future<void> profileUpdateBusy(Exam<AppDrive> exam) =>
    _withProfile(exam, () async {
      final drive = exam.drive;
      final before = [exam.a.entry, exam.b.entry];
      final profile = await drive.save('会加服务器的订阅', before);
      await drive.use(profile);
      await exam.connect();
      var done = false;
      var broken = 0;
      Future<void> load() async {
        while (!done) {
          if (await download() == Node.bytes) continue;
          broken++;
          return;
        }
      }

      final loads = Future.wait([for (var i = 0; i < 3; i++) load()]);
      await exam.rest(500);
      await drive.saveText(
        profile.label,
        AppDrive.profile([
          ...before,
          exam.b.entry.replaceFirst('name: B', 'name: C'),
        ]),
        over: profile,
      );
      exam.check('新订阅用上了', await drive.applied());
      done = true;
      await loads;
      exam.check('正在下载的没被打断', broken == 0, '3 路断了 $broken 路');
      await exam.answers('via-A');
    });

/// Refusing the profile or stopping on it is fine, opening the network is not.
Future<void> _useless(Exam<AppDrive> exam, String label, String text) =>
    _withProfile(exam, () async {
      final drive = exam.drive;
      await exam.connect();
      exam.phase(Duty.held, carries: false);
      try {
        await drive.use(await drive.saveText(label, text));
        await drive.applied();
      } on Object catch (error) {
        exam.say('refused: $error');
      }
      await exam.rest(1000);
      await drive.use(drive.usual);
      await drive.connect();
      exam.phase(Duty.held);
      await exam.answers('via-A');
    });

Future<void> emptyProfile(Exam<AppDrive> exam) =>
    _useless(exam, '空订阅', 'proxies: []\nrules: []\n');

Future<void> garbageProfile(Exam<AppDrive> exam) => _useless(
  exam,
  '其实是网页',
  '<!doctype html><title>Login</title><p>Your plan has expired.</p>',
);

Future<void> allUnknownProfile(Exam<AppDrive> exam) =>
    _useless(exam, '全是认不出的节点', AppDrive.profile(_unknown));
