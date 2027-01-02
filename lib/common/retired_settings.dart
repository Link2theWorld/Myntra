import 'package:fl_clash/common/constant.dart';
import 'package:flutter/services.dart' show PhysicalKeyboardKey;

const _themeUpgrade = 7;
const _keptHotKeys = {'start', 'view'};

const _retiredKeys = {'davProps', 'dav', 'excludeSSIDs', 'overrideDns'};

const _retiredKeysIn = {
  'appSettingProps': {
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
  },
  'themeProps': {
    'colorStyle',
    'fontFamily',
    'liquidGlass',
    'primaryColors',
    'pureBlack',
    'schemeVariant',
    'sidebarBlur',
    'systemFontFamily',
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
    'routing-mark',
    'secret',
    'tcp-concurrent',
    'test-url',
    'tun-override',
    'tun-override-keys',
    'unified-delay',
  },
};

/// A version gone back to says these were overridden when it finds no word of
/// it, so that only a value other than these was somebody's.
const _formerKernel = {
  'geodata-loader': 'memconservative',
  'ipv6': false,
  'tcp-concurrent': true,
  'test-url': defaultTestUrl,
  'unified-delay': true,
};

/// What a version without them tells once to who used it, in this order. The
/// names are stored.
enum RetiredFeature {
  certificate,
  onDemand,
  script,
  kernel,
  userAgent,
  webdav,
  custom,
  servers,
  rulesMoved,
  rulesConfirm,
  rulesDropped,
  shortcuts,
  appearance,
}

/// Drops the actions that are gone by name: one that can't be read would take
/// the whole list with it.
Map<String, Object?> keepHotKeys(Map<String, Object?> json) =>
    switch (json['hotKeyActions']) {
      final List<Object?> actions => {
        ...json,
        'hotKeyActions': [
          for (final action in actions)
            if (action is Map && _keptHotKeys.contains(action['action']))
              action,
        ],
      },
      _ => json,
    };

Map<String, Object?> leaveDirectMode(Map<String, Object?> json) =>
    _section(json, 'patchClashConfig')['mode'] == 'direct'
    ? _withIn(json, 'patchClashConfig', {'mode': 'global'})
    : json;

/// The color is still saved, since a version before this one takes the system's
/// when it finds none.
Map<String, Object?> fixPrimaryColor(Map<String, Object?> json) =>
    json['themeProps'] is Map
    ? _withIn(json, 'themeProps', {'primaryColor': defaultPrimaryColor})
    : json;

/// Whether [json] should be saved again to be rid of what it still carries.
bool hasRetiredKeys(Map<String, Object?> json) =>
    json.keys.any(_retiredKeys.contains) ||
    _retiredKeysIn.entries.any(
      (entry) => _section(json, entry.key).keys.any(entry.value.contains),
    );

/// What the settings alone tell of. Settings are saved whole, so that only a
/// value other than the former default was somebody's. Those of a backup don't
/// tell the step they were [upgradedFrom].
Set<RetiredFeature> retiredFeaturesIn(
  Map<String, Object?> json, {
  required int? upgradedFrom,
  required bool isWindows,
}) {
  final app = _section(json, 'appSettingProps');
  final clash = _section(json, 'patchClashConfig');
  final dav = _section(json, json['davProps'] is Map ? 'davProps' : 'dav');
  return {
    if (app['checkCertificate'] == false) RetiredFeature.certificate,
    if (_isFilled(json['excludeSSIDs'])) RetiredFeature.onDemand,
    if (_changedKernel(clash)) RetiredFeature.kernel,
    if (_isFilled(clash['global-ua'])) RetiredFeature.userAgent,
    if (_isFilled(dav['uri'])) RetiredFeature.webdav,
    if (_changedHotKeys(json['hotKeyActions'], isWindows: isWindows))
      RetiredFeature.shortcuts,
    if (_changedLook(app, _section(json, 'themeProps'), upgradedFrom))
      RetiredFeature.appearance,
  };
}

bool _changedKernel(Map<String, Object?> clash) =>
    _isFilled(clash['dns-override-keys']) ||
    _isFilled(clash['tun-override-keys']) ||
    switch (clash['general-override-keys']) {
      final List<Object?> keys => keys.any(
        (key) => clash[key] != null && clash[key] != _formerKernel[key],
      ),
      _ => false,
    };

final _formerHotKeys = {
  'mode': PhysicalKeyboardKey.keyM.usbHidUsage,
  'proxy': PhysicalKeyboardKey.keyP.usbHidUsage,
  'delayTest': PhysicalKeyboardKey.keyD.usbHidUsage,
};

bool _changedHotKeys(Object? actions, {required bool isWindows}) {
  bool isDefault(Map<Object?, Object?> action) {
    final modifiers = action['modifiers'];
    return !isWindows &&
        _formerHotKeys[action['action']] == action['key'] &&
        modifiers is List &&
        modifiers.length == 2 &&
        modifiers.toSet().containsAll(const ['control', 'alt']);
  }

  return actions is List &&
      actions.whereType<Map<Object?, Object?>>().any(
        (action) =>
            action['key'] != null &&
            !_keptHotKeys.contains(action['action']) &&
            !isDefault(action),
      );
}

/// Upgrades up to [_themeUpgrade] put the colors and the glass back anyway.
bool _changedLook(
  Map<String, Object?> app,
  Map<String, Object?> theme,
  int? upgradedFrom,
) {
  final animation =
      app['tabAnimation'] ?? (app['isAnimateToPage'] == true ? 'slide' : null);
  final glass = theme['liquidGlass'];
  return _isFilled(theme['systemFontFamily']) ||
      theme['pureBlack'] == true ||
      app['floatingNavigationBar'] == false ||
      animation != null && animation != 'fade' ||
      (upgradedFrom == null
              ? theme.containsKey('colorStyle')
              : upgradedFrom >= _themeUpgrade && theme.isNotEmpty) &&
          (theme['primaryColor'] != defaultPrimaryColor ||
              theme['colorStyle'] != null && theme['colorStyle'] != 'vivid' ||
              glass != null && glass != 'standard' && glass != true ||
              theme['sidebarBlur'] == true);
}

bool _isFilled(Object? value) => switch (value) {
  final String text => text.trim().isNotEmpty,
  final Iterable<Object?> values => values.isNotEmpty,
  _ => false,
};

Map<String, Object?> _section(Map<String, Object?> json, String key) =>
    switch (json[key]) {
      final Map<Object?, Object?> section => {
        for (final MapEntry(:key, :value) in section.entries) '$key': value,
      },
      _ => const {},
    };

Map<String, Object?> _withIn(
  Map<String, Object?> json,
  String key,
  Map<String, Object?> values,
) => {
  ...json,
  key: {..._section(json, key), ...values},
};
