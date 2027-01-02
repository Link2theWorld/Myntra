import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

import 'preferences.dart';
import 'print.dart';
import 'retired_settings.dart';
import 'system.dart';
import 'task.dart';

typedef MigrationTransform =
    Future<MigrationData> Function(Map<String, Object?> configMap);

abstract interface class MigrationStore {
  /// False when the backing store could not be opened at all, as opposed to a
  /// store that opened but holds nothing.
  Future<bool> get isAvailable;

  Future<Map<String, Object?>?> getConfigMap();

  Future<int> getVersion();

  Future<Map<String, Object?>?> getClashConfigMap();

  Future<void> restore(MigrationData data);

  Future<bool> saveConfig(Config config);

  Future<void> clearClashConfig();

  Future<void> setVersion(int version);

  Future<int> getUpgradeVersion();

  Future<void> setUpgradeVersion(int version);

  Future<void> noteRetired(Set<RetiredFeature> features);

  Future<void> forgetAppliedConfig();
}

class _AppMigrationStore implements MigrationStore {
  const _AppMigrationStore();

  @override
  Future<bool> get isAvailable => preferences.isInit;

  @override
  Future<Map<String, Object?>?> getConfigMap() => preferences.getConfigMap();

  @override
  Future<int> getVersion() => preferences.getVersion();

  @override
  Future<Map<String, Object?>?> getClashConfigMap() =>
      preferences.getClashConfigMap();

  @override
  Future<void> restore(MigrationData data) {
    return database.restore(
      data.profiles,
      data.scripts,
      data.rules,
      data.disabledRules,
      data.proxyGroups,
      clashProviders: data.clashProviders,
    );
  }

  @override
  Future<bool> saveConfig(Config config) => preferences.saveConfig(config);

  @override
  Future<void> clearClashConfig() => preferences.clearClashConfig();

  @override
  Future<void> setVersion(int version) => preferences.setVersion(version);

  @override
  Future<int> getUpgradeVersion() => preferences.getUpgradeVersion();

  @override
  Future<void> setUpgradeVersion(int version) =>
      preferences.setUpgradeVersion(version);

  @override
  Future<void> noteRetired(Set<RetiredFeature> features) =>
      preferences.addRetiredFeatures(features);

  @override
  Future<void> forgetAppliedConfig() => preferences.saveAppliedConfigMd5(null);
}

class Migration {
  final MigrationStore _store;
  final MigrationTransform _migrateV0;
  final bool _isDesktop;

  Migration({
    required MigrationStore store,
    MigrationTransform? migrateV0,
    bool? isDesktop,
  }) : _store = store,
       _migrateV0 = migrateV0 ?? oldToNowTask,
       _isDesktop = isDesktop ?? system.isDesktop;

  static const currentVersion = 1;

  /// One-off setting changes for upgrades, apart from [currentVersion], which
  /// backups carry and an older app refuses when it is newer than its own.
  static const upgradeVersion = 9;

  static const Map<int, Config Function(Config config)> _upgrades = {
    1: _changeNothing,
    2: _changeNothing,
    3: _changeNothing,
    4: _changeNothing,
    5: _fixFormerDefaultHosts,
    6: _replayTipsForTheLanBlock,
    7: _changeNothing,
    8: _dropFormerChinaBypassDefaults,
    9: _changeNothing,
  };

  static const _unset = Object();

  Future<Config> run({Object? configMap = _unset}) async {
    final resolvedMap = identical(configMap, _unset)
        ? await _store.getConfigMap()
        : configMap as Map<String, Object?>?;
    final version = await _store.getVersion();
    if (version > currentVersion) {
      throw StateError(
        'Local data version $version is newer than $currentVersion.',
      );
    }
    final from = await _orNull(() => _noteRetired(resolvedMap));
    final config = await _migrate(resolvedMap, version);
    return from == null
        ? config
        : await _orNull(
                () => _upgrade(config, stored: resolvedMap, from: from),
              ) ??
              config;
  }

  /// What fails is tried again on the next start, which it does not prevent.
  Future<T?> _orNull<T>(Future<T> Function() step) async {
    try {
      return await step();
    } catch (error) {
      commonPrint.log(
        'upgrading failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  /// Before any save, which leaves out what somebody used.
  Future<int> _noteRetired(Map<String, Object?>? stored) async {
    final from = await _store.getUpgradeVersion();
    if (stored != null && (from < upgradeVersion || hasRetiredKeys(stored))) {
      final used = retiredFeaturesIn(
        stored,
        upgradedFrom: from,
        isWindows: system.isWindows,
      );
      if (used.isNotEmpty) await _store.noteRetired(used);
    }
    return from;
  }

  Future<Config> _upgrade(
    Config config, {
    required Map<String, Object?>? stored,
    required int from,
  }) async {
    var upgraded = config;
    if (stored != null) {
      for (var version = from + 1; version <= upgradeVersion; version++) {
        upgraded = _upgrades[version]!(upgraded);
      }
      if ((upgraded != config || hasRetiredKeys(stored)) &&
          !await _store.saveConfig(upgraded)) {
        return config;
      }
    }
    if (from < upgradeVersion) {
      if (stored != null && !_isDesktop) {
        await _store.forgetAppliedConfig();
      }
      await _store.setUpgradeVersion(upgradeVersion);
    }
    return upgraded;
  }

  Future<Config> _migrate(Map<String, Object?>? configMap, int version) async {
    var oldVersion = version;
    Config? config;
    if (oldVersion == currentVersion) {
      if (configMap != null && _isV0(configMap)) {
        try {
          config = Config.strictFromJson(configMap);
        } catch (_) {
          oldVersion = 0;
        }
      } else {
        config = Config.realFromJson(configMap);
      }
      if (config != null) {
        return config;
      }
    }

    MigrationData data = MigrationData(configMap: configMap);
    var shouldClearClashConfig = false;
    if (oldVersion == 0) {
      final clashConfigMap = await _store.getClashConfigMap();
      if (_isV0(configMap) && configMap != null) {
        final legacyConfigMap = Map<String, Object?>.from(configMap);
        if (clashConfigMap != null) {
          legacyConfigMap['patchClashConfig'] = clashConfigMap;
          shouldClearClashConfig = true;
        }
        data = await _migrateV0(legacyConfigMap);
      } else if (clashConfigMap != null) {
        final currentConfigMap = Map<String, Object?>.from(
          configMap ?? const {},
        );
        currentConfigMap.putIfAbsent('patchClashConfig', () => clashConfigMap);
        data = MigrationData(configMap: currentConfigMap);
        shouldClearClashConfig = true;
      }
    }

    config = Config.realFromJson(data.configMap);
    await _store.restore(data);
    if (!await _store.saveConfig(config)) {
      // An unopenable store is reported later by the corrupt-cache dialog,
      // which offers a reset; failing here would hide that path.
      if (await _store.isAvailable) {
        throw StateError('Failed to save migrated preferences');
      }
      return config;
    }
    if (shouldClearClashConfig) {
      await _store.clearClashConfig();
    }
    await _store.setVersion(currentVersion);
    return config;
  }
}

/// For a step whose setting is gone; every version up to
/// [Migration.upgradeVersion] has to keep one.
Config _changeNothing(Config config) => config;

// Wrong former defaults, which stored lists keep as the user's own entries.
final _formerBypassDefaults = {
  '172.2*': [for (var i = 0; i < 10; i++) '172.2$i.*'],
};

Config _fixFormerDefaultHosts(Config config) => config.copyWith(
  networkProps: config.networkProps.copyWith(
    bypassDomain: _replacing(
      config.networkProps.bypassDomain,
      _formerBypassDefaults,
    ),
  ),
);

List<String> _replacing(List<String> hosts, Map<String, List<String>> former) {
  if (!hosts.any(former.containsKey)) {
    return hosts;
  }
  final added = <String>{};
  return [
    for (final host in hosts)
      ...switch (former[host]) {
        null => [host],
        final replacements => [
          for (final replacement in replacements)
            if (!hosts.contains(replacement) && added.add(replacement))
              replacement,
        ],
      },
  ];
}

// Since this step the first-run tips explain the LAN block, which only the
// desktop has.
Config _replayTipsForTheLanBlock(Config config) => system.isDesktop
    ? config.copyWith(
        appSettingProps: config.appSettingProps.copyWith(homeTipsShown: false),
      )
    : config;

const _formerChinaBypassDefaults = <String, List<String>>{
  '*zhihu.com': [],
  '*zhimg.com': [],
  '*jd.com': [],
  '100ime-iat-api.xfyun.cn': [],
  '*360buyimg.com': [],
};

Config _dropFormerChinaBypassDefaults(Config config) => config.copyWith(
  networkProps: config.networkProps.copyWith(
    bypassDomain: _replacing(
      config.networkProps.bypassDomain,
      _formerChinaBypassDefaults,
    ),
  ),
);

bool _isV0(Map<String, Object?>? configMap) =>
    configMap?['proxiesStyle'] != null;

final migration = Migration(store: const _AppMigrationStore());
