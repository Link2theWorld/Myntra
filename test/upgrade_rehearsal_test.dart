import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/bootstrap.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/common/preferences_store.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/database/database.dart' as app;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:sqlite3/sqlite3.dart';

import 'core/desktop/fake_concord_helper.dart';
import 'helpers/fake_desktop_window.dart';
import 'plugins/code_forge/support.dart' show initEditorNative;

/// Starts this version on what earlier releases really left, which is kept out
/// of the repository. [_samples] holds `<release>-<system>/<use>/`, each with
/// `data.tar.gz`, `contents.json`, `secrets.json` and its backups; the broken
/// ones are under `坏样本`. Nothing here leaves the machine.
const _samples = String.fromEnvironment('OLD_DATA');
const _core = String.fromEnvironment('CONCORD_CORE');

const _broken = '坏样本';

typedef _Secrets = ({_MemorySecrets profiles, _MemorySecrets panels});

/// Called before and after everything that is written, to look at what a power
/// cut there would leave.
void Function()? _onWrite;

class _MemorySecrets implements SecretStore {
  final values = <String, String>{};
  var answers = true;

  @override
  Future<String?> read(String account) async =>
      answers ? values[account] : throw const SecretStoreException('read', -1);

  @override
  Future<void> write(String account, String secret) async {
    if (!answers) throw const SecretStoreException('write', -1);
    _onWrite?.call();
    values[account] = secret;
    _onWrite?.call();
  }

  @override
  Future<void> delete(String account) async => values.remove(account);
}

class _WatchedPreferences extends SharedPreferencesStorePlatform {
  _WatchedPreferences(this._store);

  final SharedPreferencesStorePlatform _store;

  Future<bool> _write(Future<bool> Function() write) async {
    _onWrite?.call();
    final result = await write();
    _onWrite?.call();
    return result;
  }

  @override
  Future<bool> clear() => _write(_store.clear);

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      _write(() => _store.clearWithParameters(parameters));

  @override
  Future<Map<String, Object>> getAll() => _store.getAll();

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => _store.getAllWithParameters(parameters);

  @override
  Future<bool> remove(String key) => _write(() => _store.remove(key));

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _write(() => _store.setValue(valueType, key, value));
}

/// Lets nothing off this machine, and keeps what asked.
final class _StayingHome extends IOOverrides {
  final asked = <String>[];

  Never _refuse(Object? host, int port) {
    asked.add('$host:$port');
    throw SocketException('the rehearsal goes nowhere', port: port);
  }

  @override
  Future<Socket> socketConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) async => _refuse(host, port);

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
  }) async => _refuse(host, port);
}

typedef _Sample = ({String name, Directory folder, bool phone, bool used});

File _in(Directory folder, String name) => File(p.join(folder.path, name));

List<Directory> _foldersIn(Directory folder) =>
    folder.listSync().whereType<Directory>().sortedBy((item) => item.path);

List<_Sample> _found() => [
  for (final release in _foldersIn(Directory(_samples)))
    for (final use in _foldersIn(release))
      if (_in(use, 'contents.json').existsSync())
        (
          name: '${p.basename(release.path)} ${p.basename(use.path)}',
          folder: use,
          phone: RegExp(r'(安卓|iPhone)$').hasMatch(release.path),
          used: !RegExp('刚装好|只打开过').hasMatch(use.path),
        ),
];

late Directory _root;

void _empty() {
  if (_root.existsSync()) _root.deleteSync(recursive: true);
  _root.createSync(recursive: true);
}

void _copy(Directory from, Directory to) {
  for (final item in from.listSync(recursive: true)) {
    final target = p.join(to.path, p.relative(item.path, from: from.path));
    if (item is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (item is File) {
      File(target).parent.createSync(recursive: true);
      item.copySync(target);
    }
  }
}

/// Lays out [folder] as the data of this desktop. A phone keeps the same files
/// elsewhere and its settings in a format of its own.
Future<_Secrets> _place(Directory folder, {bool phone = false}) async {
  _empty();
  final unpacked = await Directory.systemTemp.createTemp('old-data-');
  try {
    final result = await Process.run('tar', [
      '-xzf',
      p.join(folder.path, 'data.tar.gz'),
      '-C',
      unpacked.path,
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    final inner = unpacked.listSync().whereType<Directory>().single;
    for (final part
        in phone
            ? const [
                'files',
                'app/Library/Application Support',
                'group/Library/Application Support',
              ]
            : const ['']) {
      final source = Directory(p.join(inner.path, part));
      if (source.existsSync()) _copy(source, _root);
    }
  } finally {
    unpacked.deleteSync(recursive: true);
  }
  if (phone) {
    final contents = _read(_in(folder, 'contents.json')) as Map;
    _in(_root, 'shared_preferences.json').writeAsStringSync(
      jsonEncode({
        for (final MapEntry(:key, :value)
            in (contents['preferences'] as Map).entries)
          'flutter.$key': value is Map || value is List
              ? jsonEncode(value)
              : value,
      }),
    );
  }
  return _secretsOf(folder);
}

_Secrets _secretsOf(Directory folder) {
  final secrets = (profiles: _MemorySecrets(), panels: _MemorySecrets());
  final kept = _in(folder, 'secrets.json');
  if (!kept.existsSync()) return secrets;
  for (final item in (_read(kept)! as List).cast<Map<String, dynamic>>()) {
    final store = '${item['service']}'.endsWith('panel')
        ? secrets.panels
        : secrets.profiles;
    store.values['${item['account']}'] = '${item['secret']}';
  }
  return secrets;
}

Object? _read(File file) => _decoded(file.readAsStringSync());

typedef _Ledger = ({
  Map<String, Object?> library,
  Map<String, Object?> usage,
  Map<String, Object?> settings,
  Map<String, Object?> files,
});

_Ledger _ledger() {
  final settings = _in(_root, 'shared_preferences.json');
  return (
    library: _tablesOf('database.sqlite'),
    usage: _tablesOf('usage.sqlite'),
    settings: {
      if (settings.existsSync())
        if (_read(settings) case final Map<String, dynamic> stored)
          for (final MapEntry(:key, :value) in stored.entries)
            key.replaceFirst('flutter.', ''): _decoded(value),
    },
    files: {
      for (final file in _root.listSync(recursive: true).whereType<File>())
        if (!RegExp(
          r'^(database|usage|shared_preferences|Myntra\.lock|geodata)',
        ).hasMatch(p.relative(file.path, from: _root.path)))
          p.relative(file.path, from: _root.path): sha256
              .convert(file.readAsBytesSync())
              .toString(),
    },
  );
}

Object? _decoded(Object? value) {
  if (value is! String || !value.startsWith(RegExp(r'[\[{]'))) return value;
  try {
    return jsonDecode(value);
  } on FormatException {
    return value;
  }
}

/// Reads a copy, as opening a database may already write to it.
Map<String, Object?> _tablesOf(String name, [Directory? folder]) {
  final home = folder ?? _root;
  if (!_in(home, name).existsSync()) return const {};
  final copy = Directory.systemTemp.createTempSync('ledger-');
  try {
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = _in(home, '$name$suffix');
      if (file.existsSync()) file.copySync(p.join(copy.path, '$name$suffix'));
    }
    final database = sqlite3.open(p.join(copy.path, name));
    try {
      return {
        for (final table in database.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        ))
          '${table['name']}': {
            for (final (index, row)
                in database
                    .select('SELECT * FROM "${table['name']}" ORDER BY 1')
                    .indexed)
              '$index': {for (final key in row.keys) key: '${row[key]}'},
          },
      };
    } finally {
      database.close();
    }
  } finally {
    copy.deleteSync(recursive: true);
  }
}

Future<Map<String, Object?>> _inBackup(File archive) async {
  final folder = await Directory.systemTemp.createTemp('backup-');
  try {
    final bytes = ZipDecoder()
        .decodeBytes(archive.readAsBytesSync())
        .findFile('database.sqlite')!
        .content;
    _in(folder, 'database.sqlite').writeAsBytesSync(bytes);
    return _tablesOf('database.sqlite', folder);
  } finally {
    folder.deleteSync(recursive: true);
  }
}

/// What a restore brings back row by row. Rules are put in order anew, and only
/// what comes before what counts.
Map<String, Object?> _rowsOf(Map<String, Object?> library) {
  List<Map<String, String>> rows(String table) =>
      ((library[table] as Map?) ?? const {}).values
          .cast<Map<String, String>>()
          .toList();
  return {
    for (final table in const [
      'scripts',
      'disabled_rules',
      'proxy_groups',
      'custom_proxies',
      'proxy_dialers',
      'clash_providers',
    ])
      table: rows(table),
    'rules': rows('rules')
        .sortedBy((row) => '${row['profile_id']} ${row['order']}')
        .map((row) => {...row}..remove('order'))
        .toList(),
  };
}

/// Where [after] says something else than [before], with what it says now.
Map<String, Object?> _changes(Object? before, Object? after, [String at = '']) {
  if (before is Map && after is Map) {
    return {
      for (final key in {...before.keys, ...after.keys})
        ..._changes(before[key], after[key], at.isEmpty ? '$key' : '$at.$key'),
    };
  }
  return const DeepCollectionEquality().equals(before, after)
      ? const {}
      : {at: after};
}

Map<String, Object?> _allChanges(_Ledger before, _Ledger after) => {
  ..._changes(before.library, after.library, 'library'),
  ..._changes(before.usage, after.usage, 'usage'),
  ..._changes(before.settings, after.settings, 'settings'),
  ..._changes(before.files, after.files, 'files'),
};

/// Settings this version has no place for. Each was asked for by somebody, so
/// one more here is a feature lost.
const _gone = {
  'appSettingProps': {
    'checkCertificate',
    'dashboardWidgets',
    'developerMode',
    'disabledServices',
    'filters',
    'floatingNavigationBar',
    'onlyStatisticsProxy',
    'serviceOrder',
    'tabAnimation',
    'tableColumnWidths',
    'userAgents',
  },
  'patchClashConfig': {
    'disable-keep-alive',
    'dns',
    'dns-override-keys',
    'external-controller',
    'find-process-mode',
    'general-override-keys',
    'geodata-loader',
    'global-ua',
    'interface-name',
    'interface-name-mode',
    'ipv6',
    'keep-alive-idle',
    'keep-alive-interval',
    'mitm',
    'routing-mark',
    'secret',
    'tcp-concurrent',
    'test-url',
    'tun-override',
    'tun-override-keys',
    'unified-delay',
  },
  'proxiesStyleProps': {'cardType', 'iconStyle', 'layout', 'type'},
  'themeProps': {
    'colorStyle',
    'liquidGlass',
    'primaryColors',
    'pureBlack',
    'sidebarBlur',
    'systemFontFamily',
  },
  'vpnProps': {'enable'},
};

final _goneSettings = {
  'settings.config.davProps',
  'settings.config.excludeSSIDs',
  for (final MapEntry(key: section, value: names) in _gone.entries)
    for (final name in names) 'settings.config.$section.$name',
};

/// What an upgrade may change, by where it stands.
bool _isExpected(String at, Object? now, {required bool used}) {
  if (now == null &&
      _goneSettings.any((gone) => at == gone || at.startsWith('$gone.'))) {
    return true;
  }
  return switch (at) {
    'settings.upgradeVersion' => now == 9,
    'settings.config.hotKeyActions' => (now! as List).every(
      (item) => const {'start', 'view'}.contains((item as Map)['action']),
    ),
    // Only the sites an older default sent past the system proxy.
    'settings.config.networkProps.bypassDomain' =>
      !used && !'$now'.contains('zhihu'),
    // Phones never had it, and only an iPhone reads it.
    'settings.config.vpnProps.killSwitch' => now == true,
    'settings.config.patchClashConfig.mode' => used && now == 'global',
    'settings.config.themeProps.primaryColor' => used,
    'settings.retired_pending' ||
    'settings.retired_seen' ||
    'files.site-rules.json' => used,
    // An older start numbers the rows too, once it gets that far.
    _ when RegExp(r'^library\.profiles\.\d+\.order$').hasMatch(at) => true,
    _
        when RegExp(
          r'^library\.profiles\.\d+\.(url|age_secret_key)$',
        ).hasMatch(at) =>
      now == profileSecretSentinel,
    _ => false,
  };
}

/// What waits for a change to settle would outlive the run.
class _SetupAction extends SetupAction {
  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {}
}

class _Run {
  _Run(this.container, this.service);

  final ProviderContainer container;
  final ConcordService? service;

  List<Profile> get profiles => container.read(profilesProvider);

  SiteRules get rules => container.read(siteRuleListProvider).rules;

  Set<RetiredFeature> get told => container.read(upgradeActionProvider);

  Future<void> restore(
    File archive, {
    bool isOverride = false,
    PanelPairingsPrompt? unlockPairings,
  }) async {
    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            restoreStrategy: isOverride
                ? RestoreStrategy.override
                : RestoreStrategy.compatible,
          ),
        );
    await container
        .read(backupActionProvider.notifier)
        .restore(
          RestoreOption.all,
          (_) async => archive.path,
          unlockPairings: unlockPairings,
        );
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Everything the app does until its window shows, then [use]. What is left
/// running ends, as it would with the process.
Future<T> _start<T>(
  _Secrets secrets,
  Future<T> Function(_Run run) use, {
  bool phone = false,
  bool guarded = false,
}) async {
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = _WatchedPreferences(
    AtomicFilePreferencesStore(appPath.sharedPreferencesPath),
  );
  await appPath.rebind();
  await preferences.rebind();
  final database = app.Database.onFile(_in(_root, 'database.sqlite'));
  app.database = database;
  final service = phone
      ? null
      : ConcordService(
          _core,
          geodataPath: 'core/geodata',
          helper: guarded ? FakeConcordHelper().helper : null,
        );
  ProviderContainer? container;
  try {
    await service?.start();
    await service?.initialize(_root.path);
    container =
        await bootstrap.init(
            15,
            concordCore: service == null
                ? null
                : CoreController.scoped(service),
            overrides: [
              // No phone has a store the app keeps addresses in.
              profileSecretsProvider.overrideWithValue(
                ProfileSecrets(store: phone ? null : secrets.profiles),
              ),
              secretStoreProvider.overrideWithValue(secrets.panels),
              setupActionProvider.overrideWith(_SetupAction.new),
            ],
          )
          ..listen(profilesProvider, (_, _) {});
    return await use(_Run(container, service));
  } finally {
    await pumpEventQueue();
    container?.dispose();
    await service?.close();
    await database.close();
    await singleInstanceLock.release();
  }
}

final _lineEnd = RegExp(r',([^,]+?)(?:,no-resolve)?$');

String _targetOf(String rule) => _lineEnd.firstMatch(rule)?[1] ?? '';

/// The config [profile] would run by, once the Core has found it good.
Future<Map<String, dynamic>> _configOf(
  _Run run,
  Profile profile, {
  required Mode mode,
  required bool guarded,
}) async {
  final container = run.container;
  container.read(authorizedTunEnableProvider.notifier).value = guarded
      ? TunAuthorizationState.authorized
      : TunAuthorizationState.none;
  final built = await container
      .read(setupActionProvider.notifier)
      .getProfile(
        setupState: await container.read(setupStateProvider(profile.id).future),
        patchConfig: container
            .read(patchClashConfigProvider)
            .copyWith(mode: mode),
      );
  await run.service!.checkSetup(
    SetupParams(
      base: built.base,
      selectedMap: profile.selectedMap,
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    ),
  );
  return loadPlainYaml(
        await CoreController.scoped(run.service!).buildProfile(built.base!),
      )
      as Map<String, dynamic>;
}

/// The rules of [config] that can end past the servers, its groups included.
List<String> _directRulesOf(Map<String, dynamic> config) {
  List<Map<String, dynamic>> named(String section) =>
      ((config[section] as List?) ?? const []).cast<Map<String, dynamic>>();
  final direct = {
    'DIRECT',
    for (final proxy in named('proxies'))
      if (proxy['type'] == 'direct') '${proxy['name']}',
  };
  int before;
  do {
    before = direct.length;
    for (final group in named('proxy-groups')) {
      if ((group['proxies'] as List? ?? const []).any(direct.contains)) {
        direct.add('${group['name']}');
      }
    }
  } while (direct.length > before);
  return [
    for (final rule in (config['rules'] as List).cast<String>())
      if (direct.contains(_targetOf(rule))) rule,
  ];
}

/// Those a run may have without anybody asking for them now: this machine,
/// China in that mode, and what the subscription itself says.
Future<Set<String>> _ownDirectRules(
  Profile profile, {
  required Mode mode,
  required bool guarded,
}) async {
  final file = File(await appPath.getProfilePath('${profile.id}'));
  return {
    if (guarded) 'IP-CIDR,127.0.0.0/8,DIRECT,no-resolve',
    if (mode == Mode.rule) ...{
      'RULE-SET,myntra-cn-domain,DIRECT',
      'RULE-SET,myntra-cn-ip,DIRECT,no-resolve',
      'RULE-SET,myntra-tencent,DIRECT,no-resolve',
      if (!guarded && profile.scriptId == null && file.existsSync())
        ...((loadPlainYaml(file.readAsStringSync()) as Map)['rules'] as List? ??
                const [])
            .cast<String>(),
    },
  };
}

/// [missesLists] when the rule sets a manual profile names are not there, as
/// after a restore elsewhere: it is refused until they have been fetched.
Future<void> _expectNothingNewDirect(
  _Secrets secrets, {
  bool missesLists = false,
}) async {
  for (final guarded in [false, true]) {
    await _start(secrets, guarded: guarded, (run) async {
      for (final profile in run.profiles) {
        for (final mode in [Mode.global, Mode.rule]) {
          final made = _configOf(run, profile, mode: mode, guarded: guarded);
          if (missesLists && profile.type == ProfileType.custom) {
            await expectLater(made, throwsA(isA<PathNotFoundException>()));
            continue;
          }
          final config = await made;
          expect(
            _directRulesOf(config).toSet().difference(
              await _ownDirectRules(profile, mode: mode, guarded: guarded),
            ),
            isEmpty,
            reason: '${profile.label} ${mode.name} guarded: $guarded',
          );
        }
      }
    });
  }
}

/// What the rules for sites say, whatever they are numbered.
List<String> _said(SiteRules rules) => [
  for (final rule in rules.rules)
    '${rule.site} ${rule.to.name} ${rule.target?.name} ${rule.confirmed}',
  for (final rule in rules.frozen)
    'frozen ${rule.head} ${rule.to.name} ${rule.tail}',
  for (final rule in rules.dropped) 'dropped ${rule.line}',
  for (final script in rules.scripts) 'script ${script.released}',
]..sort();

bool _tellsOfPairings(Directory folder) =>
    _in(folder, 'backup.zip').existsSync() &&
    _secretsOf(folder).panels.values.isNotEmpty;

void main() {
  if (_samples.isEmpty || _core.isEmpty) {
    test(
      'an upgrade from what earlier releases left',
      () {},
      skip: 'Give OLD_DATA and CONCORD_CORE',
    );
    return;
  }
  final network = _StayingHome();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initEditorNative();
    final temporary = await Directory.systemTemp.createTemp('rehearsal-');
    _root = Directory(p.join(temporary.resolveSymbolicLinksSync(), 'home'));
    AppPath.configureConcord(_root);
    PackageInfo.setMockInitialValues(
      appName: 'Myntra',
      packageName: 'sample',
      version: '5.3.0',
      buildNumber: '1',
      buildSignature: '',
    );
    IOOverrides.global = network;
  });
  tearDownAll(() {
    IOOverrides.global = null;
    _root.parent.deleteSync(recursive: true);
  });
  setUp(() {
    FakeDesktopWindow().install();
    network.asked.clear();
    addTearDown(() {
      _onWrite = null;
      expect(network.asked, isEmpty);
    });
  });

  for (final sample in _found()) {
    final (:name, :folder, :phone, :used) = sample;
    group(name, () {
      test('is taken over whole, once', () async {
        final secrets = await _place(folder, phone: phone);
        final before = _ledger();
        final told = await _start(secrets, phone: phone, (run) async {
          for (final profile in run.profiles) {
            final kept = secrets.profiles.values['profile_${profile.id}'];
            expect(
              (profile.url, profile.ageSecretKey),
              kept == null
                  ? (profile.url, profile.ageSecretKey)
                  : (
                      (jsonDecode(kept) as Map)['url'] ?? '',
                      (jsonDecode(kept) as Map)['ageSecretKey'] ?? '',
                    ),
            );
            expect(profile.url, isNot(profileSecretSentinel));
            if (profile.type == ProfileType.url) {
              expect(profile.url, startsWith('http'));
            }
          }
          return run.told;
        });
        final after = _ledger();
        expect(
          _allChanges(before, after)
            ..removeWhere((at, now) => _isExpected(at, now, used: used)),
          isEmpty,
        );
        expect(told, used ? isNotEmpty : isEmpty);

        final again = await _start(secrets, phone: phone, (run) async {
          return run.told;
        });
        expect(again, told);
        expect(_allChanges(after, _ledger()), isEmpty);
      });

      if (!phone) {
        test('lets nothing more past the servers', () async {
          final secrets = await _place(folder);
          await _expectNothingNewDirect(secrets);
        });
      }

      if (used) {
        test('ends up the same after a power cut anywhere', () async {
          final secrets = await _place(folder, phone: phone);
          final cuts = <(Directory, Map<String, String>)>[];
          _onWrite = () {
            final copy = Directory.systemTemp.createTempSync('power-cut-');
            addTearDown(() => copy.deleteSync(recursive: true));
            _copy(_root, copy);
            cuts.add((copy, {...secrets.profiles.values}));
          };
          Future<(Set<RetiredFeature>, List<String>)> taken() => _start(
            secrets,
            phone: phone,
            (run) async => (run.told, _said(run.rules)),
          );
          final whole = await taken();
          final after = _ledger();
          _onWrite = null;
          expect(cuts.length, greaterThan(4));
          for (final (index, (copy, kept)) in cuts.indexed) {
            _empty();
            _copy(copy, _root);
            secrets.profiles.values
              ..clear()
              ..addAll(kept);
            final (told, said) = await taken();
            expect(told, whole.$1, reason: 'cut $index');
            expect(said, whole.$2, reason: 'cut $index');
            expect(
              _allChanges(after, _ledger())..removeWhere(
                // The copy beside the rules is there once they were written
                // twice, and the order news came in is not kept.
                (at, _) =>
                    at == 'files.site-rules.last.json' ||
                    at == 'settings.retired_pending',
              ),
              isEmpty,
              reason: 'cut $index',
            );
          }
        });
      }

      for (final archive in const ['backup.zip', 'webdav.zip']) {
        final file = _in(folder, archive);
        if (!file.existsSync()) continue;
        for (final (place, isOverride) in const [
          ('a new install', false),
          ('what it came from', false),
          ('what it came from, instead of it', true),
        ]) {
          test('$archive goes back into $place', () async {
            final secrets = await _place(folder, phone: phone);
            final (profiles, said, told) = await _start(
              secrets,
              phone: phone,
              (run) async => (
                run.profiles.map((item) => (item.label, item.url)).toSet(),
                _said(run.rules),
                run.told,
              ),
            );
            final fresh = place == 'a new install';
            if (fresh) {
              _empty();
              secrets.profiles.values.clear();
              secrets.panels.values.clear();
            }
            await _start(secrets, phone: phone, (run) async {
              await run.restore(file, isOverride: isOverride);
              expect(
                run.profiles.map((item) => (item.label, item.url)).toSet(),
                profiles,
              );
              expect(_said(run.rules), said);
              expect(run.told, told);
            });
            expect(_rowsOf(_ledger().library), _rowsOf(await _inBackup(file)));
            if (!phone) {
              await _expectNothingNewDirect(secrets, missesLists: fresh);
            }
          });
        }
      }
    });
  }
  test('a backup brings its paired servers back with the password', () async {
    final sample = _found().firstWhere(
      (item) => !item.phone && _tellsOfPairings(item.folder),
    );
    _empty();
    final secrets = (profiles: _MemorySecrets(), panels: _MemorySecrets());
    await _start(
      secrets,
      (run) => run.restore(
        _in(sample.folder, 'backup.zip'),
        unlockPairings: (open) => open(BackupPassword('sample-password')),
      ),
    );
    expect(secrets.panels.values, _secretsOf(sample.folder).panels.values);
  }, timeout: const Timeout(Duration(minutes: 3)));

  Directory broken(String name) => Directory(p.join(_samples, _broken, name));

  group('what was left broken', () {
    test('settings cut off in the middle stay as they are', () async {
      final secrets = await _place(broken('设置断在一半'));
      final settings = _in(_root, 'shared_preferences.json');
      final before = settings.readAsStringSync();
      final library = _ledger().library;
      await _start(secrets, (run) async {
        expect(await preferences.isInit, isFalse);
        expect(run.profiles, hasLength(5));
        expect(_said(run.rules), contains('ads.example.com block null true'));
      });
      expect(settings.readAsStringSync(), before);
      expect(
        _changes(
          library,
          _ledger().library,
        ).keys.where((at) => !at.endsWith('.order')),
        isEmpty,
      );
    });

    test('settings of another type fall back alone', () async {
      final secrets = await _place(broken('设置里两个值类型不对'));
      await _start(secrets, (run) async {
        final settings = run.container.read(appSettingProvider);
        expect(settings.delayTestTimeout, defaultDelayTestTimeout);
        expect(settings.hideIp, isTrue);
        expect(
          run.container.read(networkSettingProvider).lanAllowList,
          hasLength(2),
        );
        expect(run.profiles, hasLength(5));
      });
      await _expectNothingNewDirect(secrets);
    });

    test('a rule and a group nobody can read stay in the library', () async {
      final secrets = await _place(broken('一行规则和一行组读不懂'));
      final library = _ledger().library;
      await _start(secrets, (run) async {
        expect(run.profiles, hasLength(5));
        expect(run.rules.rules.length + run.rules.dropped.length, 5);
      });
      final now = _ledger().library;
      expect(now['rules'], library['rules']);
      expect(now['proxy_groups'], library['proxy_groups']);
    });

    for (final name in const ['订阅只有半份', '订阅文件没了']) {
      test('a profile without its file is refused: $name', () async {
        final secrets = await _place(broken(name));
        await _start(secrets, (run) async {
          expect(run.profiles, hasLength(5));
          final current = run.container.read(currentProfileIdProvider);
          final profile = run.profiles.singleWhere(
            (item) => item.id == current,
          );
          await expectLater(
            _configOf(run, profile, mode: Mode.global, guarded: false),
            throwsA(anything),
          );
        });
      });
    }

    test('an emptied library opens as a new one', () async {
      final secrets = await _place(broken('主文件几乎是空的'));
      await _start(secrets, (run) async {
        expect(run.profiles, isEmpty);
        expect(_said(run.rules), isEmpty);
      });
    });

    test('settings of a later version are left alone', () async {
      final secrets = await _place(broken('设置的 version 是 2'));
      final before = _ledger();
      await expectLater(_start(secrets, (_) async {}), throwsStateError);
      expect(_allChanges(before, _ledger()), isEmpty);
    });

    test('a library of a later version keeps its rows', () async {
      final secrets = await _place(broken('库版本是 27'));
      final before = _ledger().library;
      await _start(secrets, (run) async => expect(run.profiles, hasLength(5)));
      expect(
        _changes(
          before,
          _ledger().library,
        ).keys.where((at) => !at.endsWith('.order')),
        isEmpty,
      );
    });

    test('addresses wait where the key store does not answer', () async {
      final secrets = await _place(broken('密钥库读不到'));
      secrets.profiles.answers = false;
      secrets.panels.answers = false;
      await _start(secrets, (run) async {
        expect(run.profiles, hasLength(5));
        for (final profile in run.profiles) {
          expect(profile.url, isEmpty);
        }
      });
      expect(
        jsonEncode(_ledger().library['profiles']),
        contains(profileSecretSentinel),
      );
    });

    test('a backup writes nowhere but here', () async {
      _empty();
      final outside = _root.parent;
      final secrets = (profiles: _MemorySecrets(), panels: _MemorySecrets());
      await _start(secrets, (run) async {
        try {
          await run.restore(
            _in(broken('备份里有往外跑的路径'), 'backup.zip'),
            isOverride: false,
          );
        } on MessageException {
          // Refusing it is as good.
        }
      });
      expect(outside.listSync().map((item) => p.basename(item.path)), [
        p.basename(_root.path),
      ]);
      expect(_root.listSync(recursive: true).whereType<Link>(), isEmpty);
    });
  });
}
