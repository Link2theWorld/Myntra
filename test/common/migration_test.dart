import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/migration.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  group('Migration', () {
    test('returns current config without rewriting storage', () async {
      final configMap = _createConfigMap()..['currentProfileId'] = 7;
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: Migration.currentVersion,
      );

      final config = await Migration(store: store).run();

      expect(config, Config.realFromJson(configMap));
      expect(config.currentProfileId, 7);
      expect(store.events, ['getConfigMap', 'getVersion']);
    });

    test(
      'reuses a preloaded config map without reading storage again',
      () async {
        final configMap = _createConfigMap()..['currentProfileId'] = 7;
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: Migration.currentVersion,
        );

        final config = await Migration(store: store).run(configMap: configMap);

        expect(config, Config.realFromJson(configMap));
        expect(store.events, ['getVersion']);
      },
    );

    test('leaves the data of a later version as it is', () async {
      final store = _FakeMigrationStore(
        configMap: _createConfigMap()..['davProps'] = {'uri': 'x'},
        version: Migration.currentVersion + 1,
        upgradeVersion: 0,
      );

      await expectLater(Migration(store: store).run(), throwsStateError);

      expect(store.events, ['getConfigMap', 'getVersion']);
    });

    for (final password in ['secret', 'v1.invalid.invalid', null]) {
      test('reads settings with a WebDAV account, whose password is $password, '
          'and keeps none of it', () async {
        final configMap = _createConfigMap()
          ..['currentProfileId'] = 7
          ..['davProps'] = {..._dav, 'password': password};
        final store = _FakeMigrationStore(configMap: configMap, version: 1);

        final config = await Migration(store: store).run();

        expect(config.currentProfileId, 7);
        expect(jsonEncode(config), isNot(contains('dav')));
        expect(store.version, Migration.currentVersion);
      });
    }

    test(
      'commits v0 cleanup and version only after migrated data is saved',
      () async {
        final configMap = <String, Object?>{
          'proxiesStyle': <String, Object?>{},
          'dav': <String, Object?>{..._dav, 'password': 'secret'},
        };
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: 0,
          clashConfigMap: <String, Object?>{'mixed-port': 7890},
        );
        final migration = Migration(
          store: store,
          migrateV0: (configMap) async {
            store.events.add('migrateV0');
            expect(configMap['patchClashConfig'], store.clashConfigMap);
            return MigrationData(
              configMap: {..._createConfigMap(), 'dav': configMap['dav']},
            );
          },
        );

        await migration.run();

        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'noteRetired',
          'getClashConfigMap',
          'migrateV0',
          'restore',
          'saveConfig',
          'clearClashConfig',
          'setVersion',
          'saveConfig',
        ]);
        expect(store.retired, {RetiredFeature.webdav});
        expect(jsonEncode(store.savedConfig), isNot(contains('dav')));
        expect(store.didClearClashConfig, isTrue);
        expect(store.version, Migration.currentVersion);
      },
    );

    test(
      'preserves legacy clash config when current-shaped data has version zero',
      () async {
        final configMap = _createConfigMap()..remove('patchClashConfig');
        final clashConfigMap = _createClashConfigMap(mixedPort: 1234);
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: 0,
          clashConfigMap: clashConfigMap,
        );

        final config = await Migration(store: store).run();

        expect(config.patchClashConfig.mixedPort, 1234);
        expect(store.savedConfig?.patchClashConfig.mixedPort, 1234);
        expect(store.didClearClashConfig, isTrue);
        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'getClashConfigMap',
          'restore',
          'saveConfig',
          'clearClashConfig',
          'setVersion',
        ]);
      },
    );

    test('does not clear legacy clash config when saving fails', () async {
      final configMap = _createConfigMap()..remove('patchClashConfig');
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: 0,
        clashConfigMap: _createClashConfigMap(mixedPort: 1234),
        configSaveResult: false,
      );

      await expectLater(
        Migration(store: store).run(),
        throwsA(isA<StateError>()),
      );

      expect(store.didClearClashConfig, isFalse);
      expect(store.version, 0);
      expect(store.events, [
        'getConfigMap',
        'getVersion',
        'getClashConfigMap',
        'restore',
        'saveConfig',
        'isAvailable',
      ]);
    });

    test('starts with defaults when the store cannot be opened', () async {
      final store = _FakeMigrationStore(
        configMap: null,
        version: 0,
        configSaveResult: false,
        available: false,
      );

      final config = await Migration(store: store).run();

      expect(config, isNotNull);
      expect(store.didClearClashConfig, isFalse);
      expect(store.version, 0);
      expect(store.events, [
        'getConfigMap',
        'getVersion',
        'getClashConfigMap',
        'restore',
        'saveConfig',
        'isAvailable',
      ]);
    });

    group('upgrade', () {
      Map<String, Object?> customized() =>
          _createConfigMap()
            ..['themeProps'] = {
              'primaryColor': 0xFF123456,
              'primaryColors': [0xFF795548, 0xFF123456],
              'schemeVariant': 'tonalSpot',
              'themeMode': 'dark',
              'pureBlack': true,
              'liquidGlass': true,
              'systemFontFamily': 'Beta Serif',
              'textScale': {'enable': true, 'scale': 1.2},
            };

      test('from any step, an old look reads as the only one left, and the '
          'mode and the text size stay', () async {
        for (var from = 0; from <= Migration.upgradeVersion; from++) {
          final store = _FakeMigrationStore(
            configMap: customized(),
            version: Migration.currentVersion,
            upgradeVersion: from,
          );

          final config = await Migration(store: store).run();

          expect(
            config.themeProps,
            const ThemeProps(
              themeMode: ThemeMode.dark,
              textScale: TextScale(enable: true, scale: 1.2),
            ),
            reason: 'from $from',
          );
          expect(store.version, Migration.currentVersion);
          expect(store.upgradeVersion, Migration.upgradeVersion);
        }
      });

      test('saves once and not again when nothing is left to change', () async {
        final configMap = customized()
          ..['networkProps'] = {
            'bypassDomain': ['172.2*'],
          };
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: Migration.currentVersion,
          upgradeVersion: 0,
        );

        final config = await Migration(store: store).run();

        expect(store.savedConfig, config);
        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'noteRetired',
          'saveConfig',
          'setUpgradeVersion',
        ]);

        final later = _FakeMigrationStore(
          configMap: jsonDecode(jsonEncode(config)) as Map<String, Object?>,
          version: store.version,
          upgradeVersion: store.upgradeVersion,
        );
        expect(await Migration(store: later).run(), config);
        expect(later.events, ['getConfigMap', 'getVersion']);
      });

      test('replaces the former default hosts it finds, once', () async {
        Future<Config> upgrade(int from) async {
          final configMap = _createConfigMap()
            ..['networkProps'] = {
              'bypassDomain': ['localhost', '172.19.*', '172.2*', '172.30.*'],
            };
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return Migration(store: store).run();
        }

        final fixed = await upgrade(4);
        expect(fixed.networkProps.bypassDomain, [
          'localhost',
          '172.19.*',
          for (var i = 0; i < 10; i++) '172.2$i.*',
          '172.30.*',
        ]);
        final kept = await upgrade(5);
        expect(kept.networkProps.bypassDomain, contains('172.2*'));
      });

      test('replaces the former defaults only, keeping the rest of the list '
          'as it was', () async {
        final configMap = _createConfigMap()
          ..['networkProps'] = {
            'bypassDomain': ['localhost', '172.2*', '172.25.*', 'localhost'],
          };
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: Migration.currentVersion,
          upgradeVersion: 4,
        );

        final config = await Migration(store: store).run();

        expect(config.networkProps.bypassDomain, [
          'localhost',
          for (var i = 0; i < 10; i++)
            if (i != 5) '172.2$i.*',
          '172.25.*',
          'localhost',
        ]);
      });

      test('shows the first-run tips again once, for the LAN block', () async {
        Future<bool> upgrade(int from) async {
          final configMap = _createConfigMap();
          (configMap['appSettingProps']!
                  as Map<String, Object?>)['homeTipsShown'] =
              true;
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          return config.appSettingProps.homeTipsShown;
        }

        expect(await upgrade(5), isFalse);
        expect(await upgrade(6), isTrue);
      });

      test(
        'removes former mainland-China default bypass domains once',
        () async {
          Future<List<String>> upgrade(int from) async {
            final configMap = _createConfigMap()
              ..['networkProps'] = {
                'bypassDomain': [
                  '*zhihu.com',
                  '*zhimg.com',
                  '*jd.com',
                  '100ime-iat-api.xfyun.cn',
                  '*360buyimg.com',
                  'localhost',
                  'custom.internal',
                ],
              };
            final store = _FakeMigrationStore(
              configMap: configMap,
              version: Migration.currentVersion,
              upgradeVersion: from,
            );
            return (await Migration(
              store: store,
            ).run()).networkProps.bypassDomain;
          }

          expect(await upgrade(7), ['localhost', 'custom.internal']);
          expect(
            await upgrade(8),
            containsAll([
              '*zhihu.com',
              '*zhimg.com',
              '*jd.com',
              '100ime-iat-api.xfyun.cn',
              '*360buyimg.com',
              'localhost',
              'custom.internal',
            ]),
          );
        },
      );

      test('a new install only records it', () async {
        final store = _FakeMigrationStore(
          configMap: null,
          version: 0,
          upgradeVersion: 0,
        );

        final config = await Migration(store: store).run();

        expect(config.themeProps, defaultThemeProps);
        expect(store.upgradeVersion, Migration.upgradeVersion);
        expect(
          store.events.where((event) => event == 'saveConfig'),
          hasLength(1),
        );
      });

      test('has nothing to tell a new install', () async {
        final store = _FakeMigrationStore(
          configMap: null,
          version: 0,
          upgradeVersion: 0,
        );
        await Migration(store: store).run();
        expect(store.events, isNot(contains('noteRetired')));
        expect(store.events, isNot(contains('forgetAppliedConfig')));
      });

      test('has a phone make its config anew, once', () async {
        final store = _FakeMigrationStore(
          configMap: _createConfigMap(),
          version: Migration.currentVersion,
          upgradeVersion: 8,
        );
        for (var start = 0; start < 2; start++) {
          await Migration(store: store, isDesktop: false).run();
        }
        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'forgetAppliedConfig',
          'setUpgradeVersion',
          'getConfigMap',
          'getVersion',
        ]);
      });

      test('has nothing to tell who left the settings alone', () async {
        for (final from in [7, 8]) {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap(),
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          await Migration(store: store).run();
          expect(store.events, [
            'getConfigMap',
            'getVersion',
            'setUpgradeVersion',
          ]);
          expect(store.retired, isEmpty);
        }
      });

      for (final (release, isWindows) in [
        ('concord-5.2.0', false),
        ('concord-5.2.0', true),
        ('android-1.0.3', false),
      ]) {
        test('has nothing to tell of the defaults of $release'
            '${isWindows ? ' on Windows' : ''}', () async {
          final stored =
              jsonDecode(
                    File(
                      'test/fixtures/settings/$release.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, Object?>;
          // Windows has none of its own.
          if (isWindows) stored['hotKeyActions'] = <Object?>[];
          for (final from in [7, 8]) {
            expect(
              retiredFeaturesIn(
                stored,
                upgradedFrom: from,
                isWindows: isWindows,
              ),
              isEmpty,
            );
            final store = _FakeMigrationStore(
              configMap: stored,
              version: Migration.currentVersion,
              upgradeVersion: from,
            );
            final config = await Migration(store: store).run();
            expect(config.currentProfileId, 7);
            expect(store.retired, isEmpty);
            expect(hasRetiredKeys(stored), isTrue);
            expect(
              hasRetiredKeys(
                jsonDecode(jsonEncode(store.savedConfig))
                    as Map<String, Object?>,
              ),
              isFalse,
            );
          }
        });
      }

      test('gets rid of a password an older version wrote again', () async {
        for (final from in [8, Migration.upgradeVersion]) {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['currentProfileId'] = 7
              ..['davProps'] = {..._dav, 'password': 'secret'},
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          expect(config.currentProfileId, 7);
          expect(store.savedConfig, config);
          expect(jsonEncode(store.savedConfig), isNot(contains('secret')));
          expect(store.retired, {RetiredFeature.webdav});
          expect(store.upgradeVersion, Migration.upgradeVersion);
        }
      });

      test('starts with the settings it has whatever fails', () async {
        for (final step in [
          'getUpgradeVersion',
          'noteRetired',
          'saveConfig',
          'setUpgradeVersion',
        ]) {
          final store = _FakeMigrationStore(
            configMap: customized()..['currentProfileId'] = 7,
            version: Migration.currentVersion,
            upgradeVersion: 8,
            failing: step,
          );
          final config = await Migration(store: store).run();
          expect(config.currentProfileId, 7, reason: step);
          expect(store.upgradeVersion, 8, reason: step);
        }
      });

      test('comes to the same however often the power goes', () async {
        Map<String, Object?> before() => customized()
          ..['excludeSSIDs'] = ['Office']
          ..['davProps'] = {..._dav, 'password': 'secret'};
        final whole = _FakeMigrationStore(
          configMap: before(),
          version: Migration.currentVersion,
          upgradeVersion: 7,
        );
        final expected = await Migration(store: whole).run();
        expect(whole.retired, {
          RetiredFeature.onDemand,
          RetiredFeature.webdav,
          RetiredFeature.appearance,
        });
        const writes = ['noteRetired', 'saveConfig', 'setUpgradeVersion'];
        expect(whole.events.where(writes.contains), writes);

        for (final lastWrite in writes) {
          final cut = _FakeMigrationStore(
            configMap: before(),
            version: Migration.currentVersion,
            upgradeVersion: 7,
            failing: lastWrite,
          );
          await Migration(store: cut).run();
          final next = _FakeMigrationStore(
            configMap: cut.savedConfig == null
                ? before()
                : jsonDecode(jsonEncode(cut.savedConfig))
                      as Map<String, Object?>,
            version: cut.version,
            upgradeVersion: cut.upgradeVersion,
          )..retired.addAll(cut.retired);
          expect(await Migration(store: next).run(), expected);
          expect(next.retired, whole.retired, reason: lastWrite);
          expect(next.upgradeVersion, whole.upgradeVersion);
          expect(
            jsonEncode(next.savedConfig ?? cut.savedConfig),
            isNot(contains('secret')),
          );
        }
      });

      test('waits for the next launch when saving fails', () async {
        final store = _FakeMigrationStore(
          configMap: customized()
            ..['networkProps'] = {
              'bypassDomain': ['172.2*'],
            },
          version: Migration.currentVersion,
          upgradeVersion: 0,
          configSaveResult: false,
        );

        final config = await Migration(store: store).run();

        expect(config.networkProps.bypassDomain, ['172.2*']);
        expect(store.upgradeVersion, 0);
      });
    });

    test('keeps what it can read of a damaged current config', () async {
      final configMap = _createConfigMap()
        ..['currentProfileId'] = 7
        ..['hotKeyActions'] = 'none';
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: Migration.currentVersion,
      );

      final config = await Migration(store: store).run();

      expect(config.currentProfileId, 7);
      expect(config.hotKeyActions, isEmpty);
      expect(store.events, ['getConfigMap', 'getVersion']);
    });
  });
}

const _dav = {'uri': 'https://dav.example', 'user': 'user'};

Map<String, Object?> _createConfigMap() =>
    jsonDecode(jsonEncode(const Config(themeProps: defaultThemeProps)))
        as Map<String, Object?>;

Map<String, Object?> _createClashConfigMap({required int mixedPort}) {
  return jsonDecode(jsonEncode(PatchClashConfig(mixedPort: mixedPort)))
      as Map<String, Object?>;
}

class _FakeMigrationStore implements MigrationStore {
  final Map<String, Object?>? configMap;
  final Map<String, Object?>? clashConfigMap;
  final bool configSaveResult;
  final bool available;

  /// The call that throws.
  final String? failing;
  final List<String> events = [];
  final Set<RetiredFeature> retired = {};

  int version;
  int upgradeVersion;
  Config? savedConfig;
  MigrationData? restoredData;
  bool didClearClashConfig = false;

  _FakeMigrationStore({
    required this.configMap,
    required this.version,
    this.upgradeVersion = Migration.upgradeVersion,
    this.clashConfigMap,
    this.configSaveResult = true,
    this.available = true,
    this.failing,
  });

  void _call(String event) {
    if (event == failing) throw StateError(event);
    events.add(event);
  }

  @override
  Future<bool> get isAvailable async {
    events.add('isAvailable');
    return available;
  }

  @override
  Future<void> clearClashConfig() async {
    events.add('clearClashConfig');
    didClearClashConfig = true;
  }

  @override
  Future<Map<String, Object?>?> getClashConfigMap() async {
    events.add('getClashConfigMap');
    return clashConfigMap;
  }

  @override
  Future<Map<String, Object?>?> getConfigMap() async {
    events.add('getConfigMap');
    return configMap;
  }

  @override
  Future<int> getVersion() async {
    events.add('getVersion');
    return version;
  }

  @override
  Future<void> restore(MigrationData data) async {
    events.add('restore');
    restoredData = data;
  }

  @override
  Future<bool> saveConfig(Config config) async {
    _call('saveConfig');
    savedConfig = config;
    return configSaveResult;
  }

  @override
  Future<void> setVersion(int version) async {
    events.add('setVersion');
    this.version = version;
  }

  @override
  Future<int> getUpgradeVersion() async =>
      failing == 'getUpgradeVersion' ? throw StateError('') : upgradeVersion;

  @override
  Future<void> setUpgradeVersion(int version) async {
    _call('setUpgradeVersion');
    upgradeVersion = version;
  }

  @override
  Future<void> noteRetired(Set<RetiredFeature> features) async {
    _call('noteRetired');
    retired.addAll(features);
  }

  @override
  Future<void> forgetAppliedConfig() async => _call('forgetAppliedConfig');
}
