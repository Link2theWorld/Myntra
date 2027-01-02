import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/dav_client.dart';
import 'package:fl_clash/common/mintyx_deploy.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/ip_quality.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/panel.dart';
import 'package:fl_clash/models/usage.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:rust_api/window.dart';

import 'profile_store.dart';

typedef _Json = Map<String, Object?>;

const _base = String.fromEnvironment(
  'SAMPLE_BASE',
  defaultValue: 'http://127.0.0.1:18080',
);

/// Opens the app, does what the plan on [_base] says, reports there, and quits.
Future<void> drive(Future<void> Function() open) async {
  final sampler = _Sampler();
  unawaited(sampler.run());
  await open();
}

class _Sampler {
  // Made before the app puts its own overrides under every later client.
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  late final _Json _plan;
  final _failed = <String>[];

  ProviderContainer get _app => globalState.container;

  Future<void> run() async {
    try {
      _plan = jsonDecode(utf8.decode(await _get('/plan.json'))) as _Json;
      await _say('plan ${_plan['kind']} on ${Platform.operatingSystem}');
      await _ready();
      await _steps();
    } catch (error, stack) {
      _failed.add('run');
      await _say('FAILED run: $error\n$stack');
    }
    await _post('failed.json', utf8.encode(jsonEncode(_failed)));
    await _say('done, ${_failed.length} failed');
    await _app
        .read(systemActionProvider.notifier)
        .handleExit()
        .timeout(const Duration(seconds: 20), onTimeout: () {});
    await Future<void>.delayed(const Duration(seconds: 3));
    exit(0);
  }

  /// Without the Helper, so the machine's own traffic stays where it is and
  /// nobody is asked for a password.
  void _goWithoutHelper() {
    _app.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.unauthorized;
  }

  Future<void> _ready() async {
    var spared = system.isMobile;
    for (var i = 0; i < 24000; i++) {
      await _wait(5);
      if (!spared) {
        try {
          _goWithoutHelper();
          spared = true;
        } catch (_) {
          // The container is not there yet.
        }
      }
      if (i % 100 != 0) continue;
      if (system.isMobile) _agree();
      try {
        if (globalState.isAttach && _app.read(initProvider)) return;
      } catch (_) {
        // The container is not there yet.
      }
    }
    throw StateError('The app did not start');
  }

  void _agree() {
    final navigator = globalState.navigatorKey.currentState;
    if (navigator == null || !navigator.canPop()) return;
    navigator.pop(true);
  }

  Future<void> _steps() async {
    for (final (index, item) in _list('subscriptions').indexed) {
      await _step('subscription $index', () => _subscribe(item as _Json));
    }
    await _step('file', _addFile);
    await _step('links', () async {
      for (final link in _list('links')) {
        await _profiles.addProfileFromLink('$link', navigate: false);
      }
    });
    await _step('global rules', _addGlobalRules);
    await _step('own servers', () async {
      final own = await _rows(customProxiesProvider, () {
        return _app.read(customProxiesProvider.notifier);
      });
      own.putAll([
        for (final item in _list('customProxies'))
          CustomProxy.fromDefinition(item as _Json),
      ]);
    });
    await _step('custom profile', _addCustom);
    await _step('panels', _addPanels);
    await _step('known hosts', () async {
      final hosts = AppSupportMintyxKnownHosts();
      for (final MapEntry(:key, :value) in _map(
        'panels',
        'knownHosts',
      ).entries) {
        await hosts.remember(key, MintyxKnownHostEntry.fromJson(value)!);
      }
    });
    await _step('settings', _applySettings);
    await _step('connect', _connect);
    // The app's own downloads go through the connection or not at all, and rule
    // sets want a Core that is surely there.
    await _step('rule sets', _addRuleSets);
    await _step('scripts', _addScripts);
    await _step('icon sets', _addIconSets);
    await _step('dav', _useDav);
    await _step('disconnect', _disconnect);
    await _step('records', _addRecords);
    // Totals by server and by quota are written every ten seconds, not on exit.
    if (_plan['nodeUsage'] != null) await _wait(11000);
    await _step('mode', () async {
      if (_plan['mode'] case final String mode) {
        final clash = _app.read(patchClashConfigProvider.notifier);
        clash.value = clash.value.copyWith(mode: Mode.values.byName(mode));
      }
    });
    await _step('window', () async {
      if (_plan['window'] case final List<Object?> box when system.isDesktop) {
        final [left, top, width, height] = box.cast<num>();
        await desktopWindow.setBounds(
          position: Offset(left.toDouble(), top.toDouble()),
          size: Size(width.toDouble(), height.toDouble()),
        );
        final now = await desktopWindow.getBounds();
        await _say('window ${now.left} ${now.top} ${now.width} ${now.height}');
      }
    });
    await _wait(1500);
    await _step('backup', _backup);
    await _step('secrets', _reportSecrets);
    if (_plan['stay'] == true) {
      await _step('connect again', _connect);
      await _wait(1000);
      await _post('ready', const []);
      await Future<void>.delayed(const Duration(minutes: 10));
    }
  }

  ProfilesAction get _profiles => _app.read(profilesActionProvider.notifier);

  Future<Profile> _newProfile(Future<void> Function() add) async {
    final before = {for (final item in _app.read(profilesProvider)) item.id};
    await add();
    for (final item in _app.read(profilesProvider)) {
      if (!before.contains(item.id)) return item;
    }
    throw StateError('No profile was added');
  }

  Future<void> _subscribe(_Json item) async {
    final profile = await _newProfile(
      () => _profiles.addProfileFromLink(
        '${item['url']}',
        label: item['label'] as String?,
        ageSecretKey: item['ageSecretKey'] as String? ?? '',
        navigate: false,
      ),
    );
    if (item['edit'] case final _Json edit) {
      _app.read(profilesProvider.notifier).updateProfile(profile.id, (profile) {
        var next = profile;
        if (edit['autoUpdateDuration'] case final int seconds) {
          next = next.copyWith(autoUpdateDuration: Duration(seconds: seconds));
        }
        if (edit['autoUpdate'] case final bool on) {
          next = next.copyWith(autoUpdate: on);
        }
        if (edit['exitTargets'] case final _Json targets) {
          next = next.copyWith(exitTargets: targets.cast());
        }
        if (edit['overrides'] case final _Json overrides) {
          next = next.copyWith(overrides: ProfileOverrides.fromJson(overrides));
        }
        return next;
      });
    }
  }

  Future<void> _addFile() async {
    if (_plan['file'] case final _Json file) {
      final path = Uri.parse('${file['from']}').path;
      await _profiles.saveLocalProfileBytes(
        await _get(path),
        label: '${file['label']}',
      );
    }
  }

  Future<void> _addScripts() async {
    final scripts = await _rows(scriptsProvider, () {
      return _app.read(scriptsProvider.notifier);
    });
    for (final item in _list('scripts').cast<_Json>()) {
      var script = Script.create(
        label: '${item['label']}',
        url: item['url'] as String?,
      );
      script = item['content'] == null
          ? await script.update()
          : await script.save('${item['content']}');
      scripts.put(script);
      if (item['usedBy'] case final String label) {
        _app
            .read(profilesProvider.notifier)
            .updateWhere(
              (profile) => profile.label == label,
              (profile) => profile.copyWith(scriptId: script.id),
            );
      }
    }
  }

  Future<void> _addGlobalRules() async {
    if (_list('sharedRules').isEmpty) return;
    final rules = await _rows(globalRulesProvider, () {
      return _app.read(globalRulesProvider.notifier);
    });
    final parsed = [
      for (final line in _list('sharedRules')) Rule.parse('$line'),
    ];
    rules.putAll(parsed);
    await _wait(500);
    final profile = _app.read(profilesProvider).first;
    final disabled = await _rows(
      profileDisabledRuleIdsProvider(profile.id),
      () {
        return _app.read(profileDisabledRuleIdsProvider(profile.id).notifier);
      },
    );
    disabled.put(parsed[_plan['skippedRule']! as int].id);
    final own = await _rows(profileRulesProvider(profile.id), () {
      return _app.read(profileRulesProvider(profile.id).notifier);
    });
    own.putAll([
      for (final line in _list('profileRules')) Rule.parse('$line'),
      for (final line in _list('exitRules'))
        Rule.parse('$line').copyWith(customExit: true),
    ]);
  }

  Future<void> _addRuleSets() async {
    final sets = _app.read(clashProvidersActionProvider.notifier);
    await _rows(clashProvidersProvider, () => null);
    for (final item in _list('ruleLists').cast<_Json>()) {
      final provider = ClashProvider.create(
        label: '${item['label']}',
        url: item['url'] as String? ?? '',
      );
      if (item['content'] case final String content) {
        await sets.putProvider(provider, content: utf8.encode(content));
      } else {
        await sets.putProvider(provider, refresh: true);
      }
    }
  }

  Future<void> _addIconSets() async {
    if (_plan['iconSets'] case {
      'url': final String url,
      'file': final _Json file,
    }) {
      final sets = _app.read(iconSetsActionProvider.notifier);
      await _rows(iconSetsProvider, () => null);
      await sets.importUrl(url);
      sets.importContent('${file['name']}', '${file['content']}');
    }
  }

  Future<void> _addCustom() async {
    if (_plan['custom'] case final _Json custom) {
      final id = _profiles.addCustomProfile('${custom['label']}');
      _app
          .read(profilesProvider.notifier)
          .updateProfile(
            id,
            (profile) => profile.copyWith(
              overrides: ProfileOverrides.fromJson(
                custom['overrides']! as _Json,
              ),
            ),
          );
      final groups = await _rows(proxyGroupsProvider(id), () {
        return _app.read(proxyGroupsProvider(id).notifier);
      });
      for (final item in custom['groups']! as List<Object?>) {
        groups.put(
          ProxyGroup.fromJson({...item! as _Json, 'id': snowflake.id}),
        );
      }
      final rules = await _rows(profileRulesProvider(id), () {
        return _app.read(profileRulesProvider(id).notifier);
      });
      rules.setAll([
        for (final line in custom['rules']! as List<Object?>)
          Rule.parse('$line'),
      ]);
      await _wait(500);
      if (custom['dialer'] case {
        'proxy': final String proxy,
        'target': final String target,
      }) {
        final own = await _app.read(customProxiesProvider.future);
        final dialers = await _rows(proxyDialersProvider(id), () {
          return _app.read(proxyDialersProvider(id).notifier);
        });
        dialers.set(own.firstWhere((item) => item.name == proxy).id, target);
      }
    }
  }

  Future<void> _addPanels() async {
    final store = _app.read(secretStoreProvider);
    if (store == null || _plan['panels'] == null) return;
    final panels = _app.read(panelServersProvider.notifier);
    await panels.ensureLoaded();
    final secrets = _map('panels', 'secrets');
    for (final item in _map('panels')['servers']! as List<Object?>) {
      final server = PanelServer.fromJson(item! as _Json);
      final secret = secrets[server.id]! as _Json;
      await store.write(
        server.id,
        PanelSecrets(
          token: secret['token'] as String? ?? '',
          privateKey: secret['privateKey'] as String? ?? '',
        ).encode(),
      );
      await panels.put(server);
    }
    for (final MapEntry(key: id, :value) in _map('panels', 'extras').entries) {
      final extras = value! as _Json;
      await preferences.savePanelLineRegion(id, '${extras['region']}');
      await preferences.savePanelClockMode(
        id,
        PanelClockMode.values.byName('${extras['clock']}'),
      );
      await preferences.savePanelClockHour12(id, extras['hour12'] as bool?);
      await preferences.savePanelWindowLayout(id, [
        for (final window in extras['layout']! as List<Object?>)
          window! as _Json,
      ]);
      await preferences.savePanelAgentFolders(
        id,
        (extras['folders']! as List<Object?>).cast(),
      );
      await preferences.savePanelTrafficPlan(id, extras['plan'] as _Json?);
    }
  }

  Future<void> _applySettings() async {
    if (_plan['settings'] case final _Json settings) {
      _Json over(String key, Object now) {
        final base = jsonDecode(jsonEncode(now)) as _Json;
        return _merged(base, settings[key]! as _Json);
      }

      final app = _app.read(appSettingProvider.notifier);
      app.value = AppSettingProps.fromJson(over('appSettingProps', app.value));
      final network = _app.read(networkSettingProvider.notifier);
      network.value = NetworkProps.fromJson(
        over('networkProps', network.value),
      );
      final vpn = _app.read(vpnSettingProvider.notifier);
      vpn.value = VpnProps.fromJson(over('vpnProps', vpn.value));
      final theme = _app.read(themeSettingProvider.notifier);
      theme.value = ThemeProps.fromJson(over('themeProps', theme.value));
      final styles = _app.read(proxiesStyleSettingProvider.notifier);
      styles.value = ProxiesStyleProps.fromJson(
        over('proxiesStyleProps', styles.value),
      );
      final clash = _app.read(patchClashConfigProvider.notifier);
      clash.value = PatchClashConfig.fromJson(
        over('patchClashConfig', clash.value),
      );
      _app.read(excludeSSIDsProvider.notifier).value =
          (settings['excludeSSIDs']! as List<Object?>).cast();
      if (settings['hotKeyActions'] case final List<Object?> keys) {
        _app.read(hotKeyActionsProvider.notifier).value = [
          for (final item in keys) HotKeyAction.fromJson(item! as _Json),
        ];
      }
      await _wait(1000);
    }
  }

  Future<void> _connect() async {
    if (_plan['connect'] != true) return;
    if (system.isDesktop) _goWithoutHelper();
    final setup = _app.read(setupActionProvider.notifier);
    final started = await setup.setRunning(true);
    await _say('running: $started ${_app.read(isStartProvider)}');
    final proxies = _app.read(proxiesActionProvider.notifier);
    await proxies.updateGroups();
    await _wait(1000);
    final groups = _app.read(groupsProvider);
    await _say('groups: ${[for (final group in groups) group.name]}');
    if (_plan['pick'] case final _Json _ when groups.isNotEmpty) {
      final selectable = groups.firstWhere(
        (group) => group.type == GroupType.Selector,
      );
      final pick = selectable.all.firstWhere(
        (proxy) => proxy.name.startsWith('Tokyo 01'),
      );
      await proxies.changeProxy(
        groupName: selectable.name,
        proxyName: pick.name,
      );
      proxies
        ..updateCurrentGroupName(selectable.name)
        ..updateCurrentUnfoldSet({
          for (final group in groups.take(2)) group.name,
        });
      await _say('picked ${pick.name} in ${selectable.name}');
    }
    final port = _app.read(patchClashConfigProvider).mixedPort;
    for (final site in _list('sites')) {
      await _step('visit $site', () => _visit('$site', port));
    }
    await _wait(3000);
    await _app.read(commonActionProvider.notifier).updateTraffic();
    if (_plan['renameOnUpdate'] == true) {
      await _step('rename', () async {
        await _get('/control/rename');
        final first = _app.read(profilesProvider).first;
        await _profiles.updateProfile(first);
        await _wait(6000);
      });
    }
  }

  Future<void> _disconnect() async {
    if (_plan['connect'] != true) return;
    await _app.read(setupActionProvider.notifier).setRunning(false);
    await _wait(1000);
    if (_map('settings', 'appSettingProps')['protectionPaused'] == true) {
      final app = _app.read(appSettingProvider.notifier);
      app.value = app.value.copyWith(protectionPaused: true);
    }
  }

  Future<void> _visit(String site, int port) async {
    if (system.isDesktop) {
      final result = await Process.run('curl', [
        ...['-sS', '--max-time', '15', '-o'],
        Platform.isWindows ? 'NUL' : '/dev/null',
        ...['-w', '%{http_code} %{size_download}'],
        ...['-x', 'http://127.0.0.1:$port', site],
      ]);
      await _say('curl $site: ${result.stdout} ${result.stderr}');
      return;
    }
    // The tunnel leaves the app itself out, so another program has to go.
    final answer = await _get(
      '/control/visit?site=${Uri.encodeQueryComponent(site)}',
    );
    await _say('visit $site: ${utf8.decode(answer)}');
  }

  Future<void> _addRecords() async {
    final now = DateTime.now();
    if (_plan['oldUsage'] case final _Json usage) {
      final apps = (usage['apps']! as _Json).cast<String, String>();
      final nodes = (usage['nodes']! as List<Object?>).cast<String>();
      final counted = <UsageKey, UsageBytes>{};
      for (final ago in (usage['days']! as List<Object?>).cast<int>()) {
        final day = now.subtract(Duration(days: ago));
        for (final (i, app) in apps.keys.indexed) {
          for (final (j, site) in (usage['sites']! as List<Object?>).indexed) {
            counted[(
              day: usageDayOf(day),
              hour: ago < usageHourlyDays ? 8 + i * 4 + j : -1,
              app: app,
              site: '$site',
              node: nodes[j % nodes.length],
            )] = (
              up: 1000 * (i + 1),
              down: 100000 * (j + 1),
            );
          }
        }
      }
      await usageDatabase.add(counted, paths: apps);
    }
    if (_plan['nodeUsage'] case final _Json usage) {
      _app.read(nodeUsageProvider.notifier).add({
        for (final MapEntry(:key, :value) in usage.entries)
          key: Traffic.fromJson(value! as _Json),
      });
    }
    if (_plan['nodeExits'] case final _Json exits) {
      await preferences.saveNodeExits({
        for (final MapEntry(:key, :value) in exits.entries)
          key: NodeExit.fromJson(value! as _Json),
      });
    }
    if (_plan['quotas'] case final _Json quotas) {
      final notifier = _app.read(serverQuotasProvider.notifier);
      for (final MapEntry(key: host, :value) in quotas.entries) {
        final quota = value! as _Json;
        notifier.set(
          host,
          resetDay: quota['resetDay']! as int,
          limitGb: (quota['limitGb']! as num).toDouble(),
        );
        notifier.add({
          host: {
            for (final MapEntry(:key, :value)
                in (quota['days']! as _Json).entries)
              now.subtract(Duration(days: int.parse(key))): value! as int,
          },
        });
      }
    }
    if (_plan['addresses'] case final List<Object?> items) {
      for (final item in items) {
        await database.ipQualitiesDao.put(
          IpQuality.fromJson(item! as _Json),
          now,
          const Duration(days: 30),
        );
      }
    }
    if (_plan['skippedUpdate'] case final String tag) {
      await preferences.saveSkippedUpdate(tag);
    }
  }

  Future<void> _useDav() async {
    if (_plan['dav'] case final _Json dav) {
      final props = DAVProps(
        uri: '${dav['uri']}',
        user: '${dav['user']}',
        password: '${dav['password']}',
        fileName: '${dav['fileName']}',
      );
      _app.read(davSettingProvider.notifier).value = props;
      await _app.read(backupActionProvider.notifier).backup((path) async {
        await DAVClient(props).upload(path);
        return true;
      });
    }
  }

  Future<void> _backup() async {
    final password = '${_map('backup')['password']}';
    await _app.read(backupActionProvider.notifier).backup((path) async {
      await _post('backup.zip', await File(path).readAsBytes());
      return true;
    }, pairingsPassword: password.isEmpty ? null : BackupPassword(password));
  }

  /// Read back by the app that wrote them: on macOS no other program may.
  Future<void> _reportSecrets() async {
    final secrets = <_Json>[];
    Future<void> take(
      SecretStore? store,
      String service,
      String account,
    ) async {
      final secret = await store?.read(account);
      if (secret == null) return;
      secrets.add({'service': service, 'account': account, 'secret': secret});
    }

    for (final server in _app.read(panelServersProvider)) {
      await take(
        _app.read(secretStoreProvider),
        secretStoreServiceName(),
        server.id,
      );
    }
    for (final profile in _app.read(profilesProvider)) {
      await take(
        profileStore(),
        'Myntra Concord profile',
        'profile_${profile.id}',
      );
    }
    await _post('secrets.json', utf8.encode(jsonEncode(secrets)));
  }

  List<Object?> _list(String key) => _plan[key] as List<Object?>? ?? const [];

  _Json _map(String key, [String? inner]) {
    final value = _plan[key] as _Json? ?? const {};
    return inner == null ? value : value[inner] as _Json? ?? const {};
  }

  /// Holds a list the screens are not showing, and waits for its rows.
  Future<T> _rows<T>(dynamic provider, T Function() notifier) async {
    _app.listen(provider as ProviderListenable<Object?>, (_, _) {});
    for (var i = 0; i < 60; i++) {
      if (_app.read(provider) case AsyncValue(hasValue: true)) break;
      await _wait(100);
    }
    return notifier();
  }

  Future<void> _step(String name, Future<void> Function() action) async {
    try {
      await action().timeout(const Duration(seconds: 90));
      await _say('ok $name');
    } catch (error, stack) {
      _failed.add(name);
      await _say('FAILED $name: $error\n$stack');
    }
  }

  Future<void> _wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  Future<void> _say(String line) => _post('log', utf8.encode(line));

  Future<List<int>> _bytesOf(HttpClientResponse response) async => [
    await for (final part in response) ...part,
  ];

  Future<Uint8List> _get(String path) async {
    final request = await _client.getUrl(Uri.parse('$_base$path'));
    return Uint8List.fromList(await _bytesOf(await request.close()));
  }

  Future<void> _post(String name, List<int> body) async {
    final request = await _client.postUrl(Uri.parse('$_base/result/$name'));
    request.contentLength = body.length;
    request.add(body);
    await (await request.close()).drain<void>();
  }
}

_Json _merged(_Json base, _Json over) => {
  ...base,
  for (final MapEntry(:key, :value) in over.entries)
    key: switch ((base[key], value)) {
      (final _Json base, final _Json over) when key != 'hosts' => _merged(
        base,
        over,
      ),
      _ => value,
    },
};
