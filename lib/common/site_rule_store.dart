import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:path/path.dart' show basename, join;

const _name = 'site-rules';

/// As it is called in a backup too.
const siteRulesFileName = '$_name.json';

/// What was kept. [damaged] when a file had to be set aside, which may have
/// taken the newest change with it.
typedef KeptSiteRules = ({SiteRules rules, bool damaged, bool lostBlock});

typedef _FileState = ({bool isBroken, SiteRulesReading? reading});

/// Keeps the rules next to a copy from before the last change, so that one of
/// the two can be read whenever the power goes.
class SiteRuleStore {
  final Future<String> Function() _directory;
  final _queue = SerialTaskScheduler();

  SiteRuleStore(this._directory);

  Future<File> _file(String suffix) async =>
      File(join(await _directory(), '$_name$suffix.json'));

  Future<File> get _current => _file('');

  Future<File> get _last => _file('.last');

  Future<KeptSiteRules> load() => _queue.run(() async {
    var damaged = false;
    for (final file in [await _current, await _last]) {
      final (:isBroken, :reading) = await _read(file);
      damaged |= isBroken;
      if (reading == null) {
        continue;
      }
      for (final entry in reading.unread) {
        _warn('a site rule cannot be read: $entry');
      }
      return (
        rules: reading.rules,
        damaged: damaged,
        lostBlock: reading.lostBlock,
      );
    }
    return (rules: const SiteRules(), damaged: damaged, lostBlock: false);
  });

  /// False when [rules] could not be kept.
  Future<bool> save(SiteRules rules) => _queue.run(() async {
    try {
      final current = await _current;
      if ((await _read(current)).reading != null) {
        await (await _last).writeAsStringAtomically(
          await current.readAsString(),
        );
      }
      await current.writeAsStringAtomically(rules.encode());
      return true;
    } on FileSystemException catch (error) {
      _warn('site rules cannot be kept: $error');
      return false;
    }
  });

  Future<void> clear() => _queue.run(() async {
    final directory = Directory(await _directory());
    if (!await directory.exists()) {
      return;
    }
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is File && basename(entry.path).startsWith('$_name.')) {
        await entry.safeDelete();
      }
    }
  });

  Future<_FileState> _read(File file) async {
    try {
      if (!await file.exists()) {
        return (isBroken: false, reading: null);
      }
      final reading = _parse(await file.readAsBytes());
      if (reading == null) {
        await _setAside(file);
      }
      return (isBroken: reading == null, reading: reading);
    } on FileSystemException catch (error) {
      _warn('${basename(file.path)} cannot be read: $error');
      return (isBroken: true, reading: null);
    }
  }

  SiteRulesReading? _parse(List<int> bytes) {
    try {
      return SiteRules.read(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  Future<void> _setAside(File file) async {
    final time = DateTime.now().toIso8601String().replaceAll(
      RegExp('[^0-9]'),
      '',
    );
    final aside = await _file('.broken-$time');
    _warn('${basename(file.path)} is broken, kept as ${basename(aside.path)}');
    await file.rename(aside.path);
  }

  void _warn(String message) =>
      commonPrint.log(message, logLevel: LogLevel.warning);
}

final siteRuleStore = SiteRuleStore(() => appPath.homeDirPath);
