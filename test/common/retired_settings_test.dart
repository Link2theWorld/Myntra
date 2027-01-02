import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _saved(Config config) =>
    jsonDecode(jsonEncode(config)) as Map<String, Object?>;

final _default = Config(
  themeProps: defaultThemeProps,
  hotKeyActions: defaultHotKeyActions,
);

/// What is left once the app no longer knows any of it.
final _without = {
  'currentProfileId': 1,
  'hotKeyActions': <Object?>[],
  'appSettingProps': {'locale': 'zh', 'autoRun': true},
  'networkProps': {'systemProxy': true},
  'themeProps': {'primaryColor': defaultPrimaryColor, 'themeMode': 'dark'},
  'patchClashConfig': {
    'mode': 'rule',
    'hosts': {'a.example': '203.0.113.7'},
  },
};

Map<String, Object?> _with(String? section, String key, Object? value) =>
    section == null
    ? {..._without, key: value}
    : {
        ..._without,
        section: {..._without[section]! as Map<String, Object?>, key: value},
      };

Map<String, Object?> _hotKey(
  String action,
  PhysicalKeyboardKey? key, [
  List<String> modifiers = const ['control', 'alt'],
]) => {'action': action, 'key': key?.usbHidUsage, 'modifiers': modifiers};

const _formerActions = [
  'start',
  'view',
  'mode',
  'proxy',
  'tun',
  'ruleMode',
  'globalMode',
  'directMode',
  'delayTest',
  'updateProfiles',
  'copyEnv',
  'exit',
];

void main() {
  group('hot keys', () {
    test('of the actions that stay keep their keys', () {
      final json = {
        ..._without,
        'hotKeyActions': [
          for (final action in _formerActions)
            _hotKey(action, PhysicalKeyboardKey.keyQ, ['meta']),
          _hotKey('an action nobody knows', PhysicalKeyboardKey.keyQ),
          'no action at all',
        ],
      };
      final config = Config.strictFromJson(json);
      expect(
        {for (final action in config.hotKeyActions) action.action: action.key},
        {
          HotAction.start: PhysicalKeyboardKey.keyQ.usbHidUsage,
          HotAction.view: PhysicalKeyboardKey.keyQ.usbHidUsage,
        },
      );
      expect(config.hotKeyActions.first.modifiers, {KeyboardModifier.meta});
    });

    test('stay empty when none is left', () {
      final json = {
        'hotKeyActions': [_hotKey('mode', PhysicalKeyboardKey.keyM)],
      };
      expect(keepHotKeys(json), {'hotKeyActions': <Object?>[]});
      expect(keepHotKeys(const {}), isEmpty);
      expect(
        Config.realFromJson({..._without, ...json}).hotKeyActions,
        isEmpty,
        reason: 'the defaults are for a new install',
      );
    });
  });

  test('direct mode reads as global, and no other mode changes', () {
    for (final mode in Mode.values) {
      final config = Config.strictFromJson(
        _with('patchClashConfig', 'mode', mode.name),
      );
      expect(
        config.patchClashConfig.mode,
        mode == Mode.direct ? Mode.global : mode,
      );
      expect(config.patchClashConfig.hosts, hasLength(1));
    }
    expect(leaveDirectMode(const {}), isEmpty);
  });

  test('any color reads as the one there is', () {
    for (final color in [null, 0xFF0088FF]) {
      final config = Config.strictFromJson(
        fixPrimaryColor(_with('themeProps', 'primaryColor', color)),
      );
      expect(config.themeProps.primaryColor, defaultPrimaryColor);
      expect(config.themeProps.themeMode.name, 'dark');
    }
    expect(fixPrimaryColor(const {}), isEmpty);
  });

  group('settings are saved again', () {
    test('for none that stays', () {
      expect(hasRetiredKeys(_without), isFalse);
      expect(hasRetiredKeys(const {}), isFalse);
      expect(hasRetiredKeys(_saved(_default)), isFalse);
    });

    for (final (section, keys) in <(String?, List<String>)>[
      (null, ['davProps', 'dav', 'excludeSSIDs', 'overrideDns']),
      (
        'appSettingProps',
        [
          'checkCertificate',
          'customUserAgent',
          'developerMode',
          'filters',
          'floatingNavigationBar',
          'isAnimateToPage',
          'onlyStatisticsProxy',
          'tabAnimation',
          'testUrl',
          'userAgents',
        ],
      ),
      (
        'themeProps',
        [
          'colorStyle',
          'fontFamily',
          'liquidGlass',
          'primaryColors',
          'pureBlack',
          'schemeVariant',
          'sidebarBlur',
          'systemFontFamily',
        ],
      ),
      (
        'patchClashConfig',
        [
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
          'routing-mark',
          'secret',
          'tcp-concurrent',
          'test-url',
          'tun-override',
          'tun-override-keys',
          'unified-delay',
        ],
      ),
    ]) {
      for (final key in keys) {
        test('for $key', () {
          expect(hasRetiredKeys(_with(section, key, null)), isTrue);
        });
      }
    }
  });

  group('what somebody used', () {
    Set<RetiredFeature> usedIn(
      Map<String, Object?> json, {
      int from = 8,
      bool isWindows = false,
    }) => retiredFeaturesIn(json, upgradedFrom: from, isWindows: isWindows);

    test('is nothing with the settings as they come', () {
      for (final from in [0, 7, 8]) {
        expect(usedIn(_saved(_default), from: from), isEmpty);
        expect(usedIn(_without, from: from), isEmpty);
        expect(usedIn(const {}, from: from), isEmpty);
      }
      expect(
        usedIn(
          _saved(const Config(themeProps: defaultThemeProps)),
          isWindows: true,
        ),
        isEmpty,
      );
    });

    for (final (section, key, value, feature)
        in <(String?, String, Object?, RetiredFeature)>[
          (
            'appSettingProps',
            'checkCertificate',
            false,
            RetiredFeature.certificate,
          ),
          (null, 'excludeSSIDs', ['Home'], RetiredFeature.onDemand),
          for (final key in ['dns-override-keys', 'tun-override-keys'])
            ('patchClashConfig', key, ['ipv6'], RetiredFeature.kernel),
          ('patchClashConfig', 'global-ua', 'Mine', RetiredFeature.userAgent),
          for (final key in ['davProps', 'dav'])
            (
              null,
              key,
              {'uri': 'https://dav.example', 'user': 'a'},
              RetiredFeature.webdav,
            ),
          (
            'themeProps',
            'systemFontFamily',
            'Georgia',
            RetiredFeature.appearance,
          ),
          ('themeProps', 'pureBlack', true, RetiredFeature.appearance),
          (
            'appSettingProps',
            'floatingNavigationBar',
            false,
            RetiredFeature.appearance,
          ),
          (
            'appSettingProps',
            'tabAnimation',
            'slide',
            RetiredFeature.appearance,
          ),
          (
            'appSettingProps',
            'isAnimateToPage',
            true,
            RetiredFeature.appearance,
          ),
        ]) {
      test('shows in $key', () {
        for (final from in [0, 8]) {
          expect(usedIn(_with(section, key, value), from: from), {feature});
        }
      });
    }

    for (final (key, value) in <(String, Object?)>[
      ('primaryColor', 0xFF0088FF),
      ('primaryColor', null),
      ('colorStyle', 'soft'),
      ('liquidGlass', 'none'),
      ('liquidGlass', false),
      ('sidebarBlur', true),
    ]) {
      test('shows in $key $value only since colors are kept', () {
        final json = _with('themeProps', key, value);
        for (final from in [7, 8]) {
          expect(usedIn(json, from: from), {RetiredFeature.appearance});
        }
        expect(usedIn(json, from: 6), isEmpty);
      });
    }

    test('is a kernel setting only once it is another than it was', () {
      const former = {
        'unified-delay': true,
        'tcp-concurrent': true,
        'ipv6': false,
        'geodata-loader': 'memconservative',
        'test-url': defaultTestUrl,
      };
      Set<RetiredFeature> usedWith(Map<String, Object?> values) => usedIn({
        ..._without,
        'patchClashConfig': {
          ...former,
          ...values,
          'general-override-keys': [...former.keys],
        },
      });

      // So 5.2.0 saves what it found no keys in.
      expect(usedWith(const {}), isEmpty);
      for (final (key, value) in const [
        ('unified-delay', false),
        ('tcp-concurrent', false),
        ('ipv6', true),
        ('geodata-loader', 'standard'),
        ('test-url', 'https://probe.example/'),
      ]) {
        expect(usedWith({key: value}), {RetiredFeature.kernel}, reason: key);
      }
    });

    test('is not what was left empty', () {
      for (final json in [
        _with(null, 'excludeSSIDs', <Object?>[]),
        _with(null, 'davProps', null),
        _with(null, 'davProps', {'uri': '', 'user': ''}),
        _with('patchClashConfig', 'global-ua', ' '),
        _with('patchClashConfig', 'general-override-keys', <Object?>[]),
        _with('themeProps', 'systemFontFamily', ''),
        _with('themeProps', 'liquidGlass', true),
        _with('appSettingProps', 'isAnimateToPage', false),
      ]) {
        expect(usedIn(json), isEmpty, reason: '$json');
      }
    });

    test('is any other hot key than the former ones', () {
      Set<RetiredFeature> usedWith(
        Map<String, Object?> hotKey, {
        bool isWindows = false,
      }) => usedIn({
        ..._without,
        'hotKeyActions': [hotKey],
      }, isWindows: isWindows);

      const used = {RetiredFeature.shortcuts};
      for (final (action, key) in [
        ('mode', PhysicalKeyboardKey.keyM),
        ('proxy', PhysicalKeyboardKey.keyP),
        ('delayTest', PhysicalKeyboardKey.keyD),
      ]) {
        expect(usedWith(_hotKey(action, key)), isEmpty);
        expect(usedWith(_hotKey(action, key), isWindows: true), used);
        expect(usedWith(_hotKey(action, key, ['alt'])), used);
        expect(usedWith(_hotKey(action, PhysicalKeyboardKey.keyQ)), used);
      }
      final kept = {for (final action in HotAction.values) action.name};
      for (final action in _formerActions) {
        expect(
          usedWith(_hotKey(action, PhysicalKeyboardKey.keyQ)),
          kept.contains(action) ? isEmpty : used,
          reason: action,
        );
        expect(usedWith(_hotKey(action, null)), isEmpty);
      }
    });

    test('is told in the order of the notice', () {
      final json = {
        ..._with('patchClashConfig', 'global-ua', 'Mine'),
        'excludeSSIDs': ['Home'],
        'appSettingProps': {
          'checkCertificate': false,
          'floatingNavigationBar': false,
        },
      };
      expect(usedIn(json).toList(), [
        RetiredFeature.certificate,
        RetiredFeature.onDemand,
        RetiredFeature.userAgent,
        RetiredFeature.appearance,
      ]);
    });
  });
}
