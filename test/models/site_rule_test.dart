import 'dart:convert';

import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

const _document = {
  'format': 1,
  'rules': [
    {
      'id': 1,
      'site': 'example.com',
      'to': 'server',
      'target': {
        'name': '东京 A',
        'profile': 88,
        'print': 'hysteria2|203.0.113.7|443',
      },
    },
    {'id': 2, 'site': 'www.bank.example', 'exact': true, 'to': 'direct'},
    {
      'id': 3,
      'site': 'ads.example',
      'to': 'block',
      'except': [91],
      'from': 7300,
    },
    {
      'id': 4,
      'site': 'old.example',
      'to': 'direct',
      'from': 7301,
      'confirmed': false,
    },
    {
      'id': 5,
      'site': 'game.example',
      'to': 'server',
      'target': {'name': '东京 A', 'or': '游戏'},
      'only': [88],
      'from': 7304,
    },
    {'id': 6, 'site': 'plain.example', 'to': 'home'},
  ],
  'frozen': [
    {
      'id': 7,
      'head': 'PROCESS-NAME,foo.exe',
      'to': 'server',
      'target': {'name': '东京 A', 'or': '游戏'},
      'only': [88],
      'from': 7302,
    },
  ],
  'dropped': [
    {'id': 8, 'line': 'RULE-SET,x,DIRECT', 'from': 7303},
  ],
  'scripts': [
    {'profile': 88, 'released': false},
  ],
  'seen': {'7300': 'a1b2c3d4', '7301': '0f9e8d7c'},
};

Map<String, Object?> _only(List<Object?> rules) => {
  'format': 1,
  'rules': rules,
  'seen': {'7300': 'a1b2c3d4', '7301': '0f9e8d7c'},
};

SiteRulesReading _read(Object? document) =>
    SiteRules.read(jsonEncode(document))!;

const _block = SiteRule(id: 1, site: 'ads.example', to: SiteRoute.block);

void main() {
  test('a document is written back as it was read', () {
    final reading = _read(_document);
    expect(reading.unread, isEmpty);
    expect(reading.lostBlock, isFalse);
    expect(jsonDecode(reading.rules.encode()), _document);
    expect(_read(jsonDecode(reading.rules.encode())).rules, reading.rules);
    expect(reading.rules.nextId, 9);
  });

  test('without a rule there is nothing but the format', () {
    const empty = SiteRules();
    expect(empty.isEmpty, isTrue);
    expect(empty.nextId, 1);
    expect(jsonDecode(empty.encode()), {'format': 1, 'rules': <Object?>[]});
    expect(_read({'format': 1}).rules, empty);
  });

  test('a broken document or a newer one is not read', () {
    for (final text in [
      '',
      '{"format": 1, "rules": [',
      '[]',
      'null',
      '{"rules": []}',
      '{"format": "1", "rules": []}',
      '{"format": 2, "rules": []}',
      '{"format": 1, "rules": {}}',
      '{"format": 1, "rules": [], "seen": []}',
    ]) {
      expect(SiteRules.read(text), isNull, reason: text);
    }
  });

  test('one broken entry takes no other with it', () {
    for (final broken in <Map<String, Object?>>[
      {'site': 'a.example', 'to': 'home'},
      {'id': 0, 'site': 'a.example', 'to': 'home'},
      {'id': 1, 'site': 'a.example', 'to': 'home'},
      {'id': 2, 'to': 'home'},
      {'id': 2, 'site': '', 'to': 'home'},
      {'id': 2, 'site': 'com', 'to': 'home'},
      {'id': 2, 'site': 'a.example,DIRECT', 'to': 'home'},
      {'id': 2, 'site': '192.168.1.1', 'to': 'home'},
      {'id': 2, 'site': 'a.example', 'to': 'home', 'exact': 'yes'},
      {'id': 2, 'site': 'a.example', 'to': 'direct', 'confirmed': 0},
      {'id': 2, 'site': 'a.example', 'to': 'server'},
      {'id': 2, 'site': 'a.example', 'to': 'server', 'target': '东京 A'},
      {
        'id': 2,
        'site': 'a.example',
        'to': 'server',
        'target': {'name': ''},
      },
      {
        'id': 2,
        'site': 'a.example',
        'to': 'server',
        'target': {'name': '东京 A', 'profile': '88'},
      },
      {'id': 2, 'site': 'a.example', 'to': 'home', 'only': <Object?>[]},
      {
        'id': 2,
        'site': 'a.example',
        'to': 'home',
        'except': ['88'],
      },
      {
        'id': 2,
        'site': 'a.example',
        'to': 'home',
        'only': [88],
        'except': [91],
      },
    ]) {
      final reading = _read(_only([_block.toJson(), broken]));
      expect(reading.rules.rules, [_block], reason: '$broken');
      expect(reading.unread, hasLength(1), reason: '$broken');
      expect(reading.lostBlock, isFalse, reason: '$broken');
      expect(reading.rules.seen, hasLength(2), reason: '$broken');
    }
  });

  test('a lost rule that may have blocked is told of', () {
    for (final broken in <Object?>[
      'ads.example',
      {'id': 2, 'site': '', 'to': 'block'},
      {'id': 2, 'site': 'ads.example'},
      {'id': 2, 'site': 'ads.example', 'to': 'reject'},
    ]) {
      expect(_read(_only([broken])).lostBlock, isTrue, reason: '$broken');
    }
    final frozen = {'format': 1, 'rules': <Object?>[]};
    expect(
      _read({
        ...frozen,
        'frozen': [
          {'id': 1, 'to': 'block'},
        ],
      }).lostBlock,
      isTrue,
    );
    expect(
      _read({
        ...frozen,
        'dropped': [
          {'id': 1},
        ],
        'scripts': [
          {'released': true},
        ],
      }).lostBlock,
      isFalse,
    );
  });

  test('a rule lost that came from an older version can be brought again', () {
    final one = _read(
      _only([
        {'id': 2, 'site': '', 'to': 'block', 'from': 7300},
      ]),
    );
    expect(one.rules.seen, {7301: '0f9e8d7c'});
    for (final broken in <Object?>[
      'ads.example',
      {'id': 2, 'site': '', 'to': 'block', 'from': '7300'},
    ]) {
      expect(_read(_only([broken])).rules.seen, isEmpty, reason: '$broken');
    }
  });

  test('nothing frozen goes direct', () {
    final reading = _read({
      'format': 1,
      'frozen': [
        {'id': 1, 'head': 'PROCESS-NAME,foo', 'to': 'direct'},
      ],
    });
    expect(reading.rules.frozen, isEmpty);
    expect(reading.unread, hasLength(1));
  });

  test('a script nobody can tell was released stays held', () {
    final reading = _read({
      'format': 1,
      'scripts': [
        {'profile': 88, 'released': 'yes'},
        {'profile': 91, 'released': true},
      ],
    });
    expect(reading.rules.scripts, const [
      HeldScript(88),
      HeldScript(91, released: true),
    ]);
  });

  test('a new rule takes the place of those it overrules', () {
    final rules = SiteRules(
      rules: [
        _block,
        SiteRule(id: 2, site: _block.site, exact: true, to: SiteRoute.home),
        SiteRule(
          id: 3,
          site: _block.site,
          to: SiteRoute.home,
          scope: const SiteScope.only({88}),
        ),
      ],
    );
    List<int> after(SiteRule rule) => [
      for (final left in rules.put(rule).rules) left.id,
    ];

    SiteRule inScope(SiteScope scope) =>
        SiteRule(id: 4, site: _block.site, to: SiteRoute.direct, scope: scope);

    expect(after(inScope(const SiteScope.all())), [2, 4]);
    expect(after(inScope(const SiteScope.only({88}))), [1, 2, 4]);
    expect(after(inScope(const SiteScope.except({88}))), [1, 2, 3, 4]);
    expect(after(_block.chosen(SiteRoute.home)), [1, 2]);
  });

  test('a rule that is changed comes after the others for its site', () {
    const scoped = SiteRule(
      id: 1,
      site: 'a.example',
      to: SiteRoute.direct,
      scope: SiteScope.only({88}),
      from: 7,
      confirmed: false,
    );
    const wide = SiteRule(id: 2, site: 'a.example', to: SiteRoute.home);
    final rules = const SiteRules(
      rules: [scoped, wide],
    ).put(scoped.chosen(SiteRoute.direct));
    expect(rules.rules.map((rule) => rule.id), [2, 3]);
    expect(rules.rules.last.confirmed, isTrue);
  });

  test('a change is taken back without what came since', () {
    final before = _read(_document).rules;
    final after = before
        .put(const SiteRule(id: 20, site: 'example.com', to: SiteRoute.direct))
        .remove({7, 8});
    final since = after.copyWith(
      rules: [
        for (final rule in after.rules)
          rule.id == 5
              ? rule.copyWith(target: const SiteTarget('东京 A', profile: 88))
              : rule,
      ],
      seen: const {},
    );
    final undone = since.undo(before: before, after: after);
    expect(undone.rules.map((rule) => rule.id), [1, 2, 3, 4, 5, 6]);
    expect(undone.rules.first, before.rules.first);
    expect(undone.rules[4].target?.profile, 88);
    expect(undone.frozen, before.frozen);
    expect(undone.dropped, before.dropped);
    expect(undone.seen, isEmpty);
  });

  test('one scope covers another only in every profile', () {
    const all = SiteScope.all();
    const only = SiteScope.only({88});
    const except = SiteScope.except({88});
    expect(all.covers(only) && all.covers(except) && all.covers(all), isTrue);
    expect(only.covers(all) || only.covers(except), isFalse);
    expect(except.covers(all) || except.covers(only), isFalse);
    expect(except.covers(const SiteScope.only({91})), isTrue);
    expect(except.covers(const SiteScope.except({88, 91})), isTrue);
    expect(const SiteScope.only({88, 91}).covers(only), isTrue);
  });

  test('an address is one site however it was asked for', () {
    const address = SiteRule(id: 1, site: '203.0.113.7', to: SiteRoute.home);
    const exact = SiteRule(
      id: 2,
      site: '203.0.113.7',
      exact: true,
      to: SiteRoute.home,
    );
    expect(address.isSameSite(exact), isTrue);
  });

  test('a rule somebody changed is their own', () {
    final rules = _read(_document).rules;
    final confirmed = rules.rules[3].chosen(SiteRoute.direct);
    expect(confirmed.from, isNull);
    expect(confirmed.confirmed, isTrue);
    final moved = rules.rules[4].chosen(
      SiteRoute.server,
      target: const SiteTarget('首尔', profile: 88),
    );
    expect(moved.scope, const SiteScope.only({88}));
    expect(moved.target, const SiteTarget('首尔', profile: 88));
  });

  test('a deleted profile is forgotten', () {
    final rules = _read(_document).rules.forgetProfile(88);
    expect(rules.rules.map((rule) => rule.id), [1, 2, 3, 4, 6]);
    expect(
      rules.rules.first.target,
      const SiteTarget('东京 A', print: 'hysteria2|203.0.113.7|443'),
    );
    expect(rules.frozen, isEmpty);
    expect(rules.scripts, isEmpty);
    expect(rules.dropped, hasLength(1));
    expect(rules.seen, hasLength(2));

    final other = _read(_document).rules.forgetProfile(91);
    expect(other.rules[2].scope, const SiteScope.all());
    expect(other.rules[4].scope, const SiteScope.only({88}));
    expect(other.rules.first.target?.profile, 88);
    expect(other.scripts, hasLength(1));
  });
}
