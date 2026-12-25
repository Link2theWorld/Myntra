import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

const _bundleId = 'io.github.link2theworld.myntra.concord';
const _name = 'Myntra Concord';
const _windowsHome = r'C:\Program Files\Myntra Concord';
const _macOSApp = '/Applications/$_name.app';

/// Python has SQLite with it, so the exam brings no library along. A column
/// this script does not know keeps its default, and one without any stops it.
const _seed = r'''
import json, os, sqlite3, sys
home, text = sys.argv[1], sys.stdin.read()
auto_run, to_tray = [flag == 'true' for flag in sys.argv[2:4]]
db = sqlite3.connect(os.path.join(home, 'database.sqlite'))
row = {
    'id': 1, 'type': 'file', 'label': 'exam', 'url': '',
    'extend_type': 'standard', 'auto_update_duration_millis': 86400000,
    'auto_update': 0, 'selected_map': '{}', 'unfold_set': '[]',
}
known = {c[1] for c in db.execute('PRAGMA table_info(profiles)')}
assert set(row) <= known, 'the profiles table has changed: %s' % known
db.execute('INSERT OR REPLACE INTO profiles (%s) VALUES (%s)' % (
    ', '.join(row), ', '.join('?' * len(row))), list(row.values()))
db.commit()
db.close()
os.makedirs(os.path.join(home, 'profiles'), exist_ok=True)
with open(os.path.join(home, 'profiles', '1.yaml'), 'w', encoding='utf-8') as f:
    f.write(text)
path = os.path.join(home, 'shared_preferences.json')
with open(path, encoding='utf-8') as f:
    stored = json.load(f)
config = json.loads(stored['flutter.config'])
config['currentProfileId'] = 1
config['appSettingProps'].update({
    'acceptedDisclaimerVersion': 1, 'autoRun': auto_run, 'autoUpdate': False,
    'autoCheckUpdate': False, 'minimizeOnExit': to_tray, 'silentLaunch': False,
})
config['patchClashConfig'].update({'mode': 'global'})
stored['flutter.config'] = json.dumps(config, ensure_ascii=False)
with open(path, 'w', encoding='utf-8') as f:
    json.dump(stored, f, ensure_ascii=False)
''';

/// The app as a user installs it, watched from outside.
final class PackageDrive implements Drive {
  PackageDrive(this.package, this.a, this.b) {
    Machine.windowsHome = _windowsHome;
  }

  /// The `.dmg` or the `-setup.exe`.
  final String package;
  final Node a;
  final Node b;

  static final home = Platform.isMacOS
      ? '${Platform.environment['HOME']}/Library/Application Support/$_bundleId'
      : '${Platform.environment['APPDATA']}\\$_bundleId';

  Future<void> install() async {
    if (Platform.isWindows) {
      await Machine.must(package, [
        ...['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-'],
        ...['/DIR=$_windowsHome', '/NOICONS'],
      ]);
      return;
    }
    final mount = await Directory.systemTemp.createTemp('concord-e2e-dmg-');
    await Machine.must('hdiutil', [
      ...['attach', package, '-nobrowse', '-readonly', '-noautoopen'],
      ...['-mountpoint', mount.path],
    ]);
    try {
      await Machine.run('rm', ['-rf', _macOSApp]);
      await Machine.must('ditto', ['${mount.path}/$_name.app', _macOSApp]);
    } finally {
      await Machine.run('hdiutil', ['detach', mount.path]);
    }
  }

  /// Nobody can answer the app's administrator prompt here.
  Future<void> installHelper() async {
    if (Platform.isWindows) {
      final sid = await Machine.powershell(
        '[Security.Principal.WindowsIdentity]::GetCurrent().User.Value',
      );
      await Machine.must(Machine.helper, [
        ...['install', '--owner-sid', sid.trim()],
      ]);
      return;
    }
    final uid = (await Machine.run('id', ['-u'])).trim();
    await Machine.admin('$_macOSApp/Contents/MacOS/MyntraConcordHelper', [
      ...['install', '--owner-uid', uid],
    ]);
  }

  /// [unattended] answers the app's own questions, as the one before it quits.
  Future<void> launch({bool unattended = false}) async {
    const yes = {'FLCLASH_ACCEPT_DISCLAIMER': '1'};
    if (Platform.isWindows) {
      await Process.start(
        '$_windowsHome\\$_name.exe',
        const [],
        environment: unattended ? yes : null,
        mode: ProcessStartMode.detached,
      );
      return;
    }
    await Machine.must('open', [
      if (unattended) ...['--env', 'FLCLASH_ACCEPT_DISCLAIMER=1'],
      ...['-n', '-a', _macOSApp],
    ]);
  }

  Future<int> count(String program) async {
    if (Platform.isWindows) {
      final list = await Machine.run('tasklist.exe', [
        ...['/FI', 'IMAGENAME eq $program.exe', '/FO', 'CSV', '/NH'],
      ]);
      return RegExp(RegExp.escape(program)).allMatches(list).length;
    }
    final pids = await Machine.run('pgrep', ['-x', program]);
    return pids.trim().isEmpty ? 0 : pids.trim().split('\n').length;
  }

  Future<bool> settles(int want, {String program = _name}) async {
    for (var i = 0; i < 100; i++) {
      if (await count(program) == want) return true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<void> killApp() => Platform.isWindows
      ? Machine.kill(_name)
      : Machine.run('pkill', ['-9', '-x', _name]);

  Future<void> quit() => Platform.isWindows
      ? Machine.run('taskkill.exe', ['/IM', '$_name.exe'])
      : Machine.run('pkill', ['-TERM', '-x', _name]);

  /// The app has to have been opened once, which makes its files.
  /// With [toTray] its window only hides when it is closed, as by default.
  Future<void> seed({required bool autoRun, bool toTray = false}) async {
    final process = await Process.start(python, [
      ...['-c', _seed, home, '$autoRun', '$toTray'],
    ]);
    final said = process.stderr.transform(utf8.decoder).join();
    process.stdin.write('''
proxies:
  - ${a.entry}
  - ${b.entry}
rules: ['MATCH,A']
''');
    await process.stdin.close();
    if (await process.exitCode != 0) {
      throw StateError('the settings were not written: ${await said}');
    }
  }

  Future<void> uninstall() => Machine.must('$_windowsHome\\unins000.exe', [
    ...['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'],
  ]);

  @override
  Future<void> connect() => launch();

  @override
  Future<void> disconnect() async {
    if (await count(_name) > 0) await quit();
    await settles(0);
  }

  @override
  Future<void> pick(String server) =>
      throw UnsupportedError('no button can be pressed from outside');

  /// Whether Flutter hands the window's words to the system's accessibility
  /// service on a runner is not known yet, so none are read.
  @override
  Future<Map<String, Claim>> says() async => const {};

  @override
  Future<void> reset() async {
    await killApp();
    await Machine.kill('concord');
    // The uninstaller of Windows takes the Helper along.
    if (Platform.isWindows && !File(Machine.helper).existsSync()) return;
    await Machine.outlivesCore();
    await Machine.tellHelper(['--strict-off']);
    await Machine.tellHelper(['--release-kill-switch']);
  }

  @override
  Future<void> close() => reset();
}
