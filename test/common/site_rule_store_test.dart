import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' show basename, join;

SiteRules _rulesFor(String site) => SiteRules(
  rules: [SiteRule(id: 1, site: site, to: SiteRoute.block)],
);

final _before = _rulesFor('before.example');
final _after = _rulesFor('after.example');

void main() {
  late Directory home;
  late SiteRuleStore store;
  late File current;
  late File last;

  setUp(() {
    home = Directory.systemTemp.createTempSync('myntra-site-rules-');
    store = SiteRuleStore(() async => home.path);
    current = File(join(home.path, 'site-rules.json'));
    last = File(join(home.path, 'site-rules.last.json'));
    addTearDown(() => home.deleteSync(recursive: true));
  });

  List<String> setAside() => [
    for (final entry in home.listSync())
      if (basename(entry.path).startsWith('site-rules.broken-'))
        basename(entry.path),
  ];

  void expectKept(
    KeptSiteRules kept,
    SiteRules rules, {
    bool damaged = false,
    bool lostBlock = false,
  }) {
    expect(kept.rules, rules);
    expect(kept.damaged, damaged);
    expect(kept.lostBlock, lostBlock);
  }

  test('without a file there are no rules and nothing is wrong', () async {
    expectKept(await store.load(), const SiteRules());
    expect(home.listSync(), isEmpty);
  });

  test('what was saved is read, next to what was before', () async {
    expect(await store.save(_before), isTrue);
    expect(last.existsSync(), isFalse);
    expect(await store.save(_after), isTrue);
    expectKept(await store.load(), _after);
    expect(SiteRules.read(last.readAsStringSync())?.rules, _before);
    expect(home.listSync(), hasLength(2));
  });

  test('saves at once leave the last one', () async {
    await Future.wait([
      for (var i = 0; i < 20; i++) store.save(_rulesFor('a$i.example')),
      store.save(_after),
    ]);
    expectKept(await store.load(), _after);
    expect(
      SiteRules.read(last.readAsStringSync())?.rules,
      _rulesFor('a19.example'),
    );
  });

  group('once the power went while saving', () {
    test(
      'the old rules are read when the new ones were half written',
      () async {
        current.writeAsStringSync(_before.encode());
        File('${current.path}.1.tmp').writeAsStringSync('{"format": 1, "ru');
        expectKept(await store.load(), _before);
      },
    );

    test('the new rules are read when they were in place', () async {
      last.writeAsStringSync(_before.encode());
      current.writeAsStringSync(_after.encode());
      expectKept(await store.load(), _after);
    });

    test('the copy is read when it is all that is left', () async {
      last.writeAsStringSync(_before.encode());
      expectKept(await store.load(), _before);
      expect(await store.save(_after), isTrue);
      expectKept(await store.load(), _after);
      expect(SiteRules.read(last.readAsStringSync())?.rules, _before);
    });
  });

  test('one broken rule takes no other with it', () async {
    final json = jsonDecode(_before.encode()) as Map<String, Object?>;
    (json['rules']! as List).add({'id': 2, 'site': 'x', 'to': 'block'});
    current.writeAsStringSync(jsonEncode(json));
    expectKept(await store.load(), _before, lostBlock: true);
    expect(setAside(), isEmpty);
  });

  for (final (name, bytes) in [
    ('broken', utf8.encode('{"format": 1, "rules": [')),
    ('empty', <int>[]),
    ('no text', [0xFF, 0xFE, 0x00]),
    ('from a newer version', utf8.encode('{"format": 2, "rules": []}')),
  ]) {
    test('a file that is $name is set aside for the copy', () async {
      current.writeAsBytesSync(bytes);
      last.writeAsStringSync(_before.encode());
      expectKept(await store.load(), _before, damaged: true);
      expect(current.existsSync(), isFalse);
      expect(File(join(home.path, setAside().single)).readAsBytesSync(), bytes);
      expectKept(await store.load(), _before);
    });
  }

  test('with the copy broken too there are no rules, and both stay', () async {
    current.writeAsStringSync('{');
    last.writeAsStringSync('[');
    expectKept(await store.load(), const SiteRules(), damaged: true);
    expect(setAside(), hasLength(2));
    expect(await store.save(_after), isTrue);
    expectKept(await store.load(), _after);
    expect(last.existsSync(), isFalse);
  });

  test('a file that broke since is not taken for the copy', () async {
    last.writeAsStringSync(_before.encode());
    current.writeAsStringSync('{');
    expect(await store.save(_after), isTrue);
    expect(SiteRules.read(last.readAsStringSync())?.rules, _before);
    expect(setAside(), hasLength(1));
    expectKept(await store.load(), _after);
  });

  test('a failure to save is told and leaves what was there', () async {
    final file = File(join(home.path, 'file'))..writeAsStringSync('');
    final blocked = SiteRuleStore(() async => file.path);
    expect(await blocked.save(_after), isFalse);
    expectKept(await blocked.load(), const SiteRules());
    expect(await store.save(_after), isTrue);
  });

  test('clearing leaves no rule file and nothing else is touched', () async {
    final other = File(join(home.path, 'site-rules-of-mine.txt'))
      ..writeAsStringSync('');
    await store.save(_before);
    await store.save(_after);
    for (final name in ['site-rules.broken-1.json', 'site-rules.json.1.tmp']) {
      File(join(home.path, name)).writeAsStringSync('');
    }
    await store.clear();
    expect(home.listSync().map((entry) => entry.path), [other.path]);
    expectKept(await store.load(), const SiteRules());
    await SiteRuleStore(() async => join(home.path, 'missing')).clear();
  });
}
