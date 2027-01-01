import 'dart:io';

import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/concord/tencent_abroad.dart';
import 'package:flutter_test/flutter_test.dart';

const defaultsDir = 'test/fixtures/defaults';
const defaultProfiles = ['servers', 'groups', 'nested'];

String readDefaultProfile(String name) =>
    File('$defaultsDir/profiles/$name.yaml').readAsStringSync();

void expectDefault(String name, String actual) {
  final file = File('$defaultsDir/$name');
  final text = actual.replaceAll(concordRefusalGroup, 'Myntra REFUSAL');
  if (autoUpdateGoldenFiles) {
    file.createSync(recursive: true);
    file.writeAsStringSync(text);
  }
  expect(
    text,
    file.readAsStringSync(),
    reason:
        'A default install no longer gets $name as before. Where that is '
        'meant, flutter test --update-goldens test/defaults records it.',
  );
}

/// Leaves out the Tencent ranges, which follow their source and not the app.
String encodeDefault(Map<String, dynamic> config) => yaml.encode({
  ...config,
  if (config['rule-providers'] case final Map<dynamic, dynamic> providers)
    'rule-providers': {
      for (final MapEntry(:key, :value) in providers.entries)
        key: value is Map && value['payload'] == tencentAbroadPrefixes
            ? {...value, 'payload': 'tencentAbroadPrefixes'}
            : value,
    },
});
