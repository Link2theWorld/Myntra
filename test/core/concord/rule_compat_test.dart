import 'dart:math';

import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/core/concord/rule_compat.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the regex of [head] is, which the Core reads in any case.
RegExp _patternOf(String head) {
  final pattern = head.substring(head.indexOf(',') + 1);
  expect(pattern, startsWith('(?i)'));
  return RegExp(pattern.substring(4), caseSensitive: false);
}

void main() {
  test('a program is known in any case, by its whole name', () {
    for (final (rule, hits, misses) in const [
      (
        'PROCESS-NAME,foo.exe',
        ['foo.exe', 'Foo.EXE'],
        ['fooxexe', 'foo.exe.bak', 'my foo.exe'],
      ),
      ('PROCESS-NAME,App (x86), v1', ['app (X86), v1'], ['App x86, v1']),
      ('PROCESS-NAME-WILDCARD,tele*', ['Telegram', 'tele'], ['my telegram']),
      ('PROCESS-NAME-WILDCARD,a?c.*', ['ABC.d'], ['ac.d', 'abcd']),
      ('PROCESS-NAME-REGEX,tele(gram|ton)', ['My Telegram 2'], ['telex']),
      (r'PROCESS-PATH,C:\Apps\foo.exe', [r'c:\apps\FOO.exe'], ['C:/foo.exe']),
      ('PROCESS-PATH-WILDCARD,*/bin/curl', ['/usr/BIN/curl'], ['/bin/curls']),
      ('PROCESS-PATH-REGEX,/opt/.*', ['/OPT/x'], ['/usr/x']),
    ]) {
      final head = concordRuleHead(rule)!;
      expect(head, startsWith(rule.substring(0, 'PROCESS-NAME'.length)));
      expect(head, contains('-REGEX,'));
      expect(','.allMatches(head), hasLength(1), reason: head);
      for (final name in hits) {
        expect(_patternOf(head).hasMatch(name), isTrue, reason: '$head $name');
      }
      for (final name in misses) {
        expect(_patternOf(head).hasMatch(name), isFalse, reason: '$head $name');
      }
    }
  });

  test('browsers are known by the name each system gives them', () {
    final browsers = _patternOf(concordProgramsNamed(concordBrowserProcesses));
    for (final name in ['Google Chrome Helper', 'chrome.exe', 'Safari']) {
      expect(browsers.hasMatch(name), isTrue, reason: name);
    }
    for (final name in ['ssh', 'curl', 'Telegram']) {
      expect(browsers.hasMatch(name), isFalse, reason: name);
    }
  });

  test('a pattern fits the same without a comma or a loose parenthesis', () {
    final random = Random(7);
    const letters = r'ab,()\.{}12';
    for (final pattern in const [
      r'^a{1,3}$',
      r'^a{2,}b{0,1}$',
      r'^(?:ab){1,2}?a{0,}$',
      r'^(a|b){1,3}(,)?$',
      r'^[a,]{1,2}[^()]*$',
      r'^(a{1,2}b){2,3}$',
      r'^(?<name>a){1,2}$',
      r'^a?\{\}?1?,?\(?b?\)\\?$',
      r'^\\[\\,(]{1,3}$',
      r'^a{2}b{1,1}.{0,4}$',
      r'^a\x2C?b,$',
      r'a,b|\,a',
      r'^[,-.a]+[^\]a]$',
      r'^\D{2}\d?\x61\u0062?$',
      r'^[\w.]{2,}?$',
    ]) {
      final head = concordRuleHead('DOMAIN-REGEX,$pattern')!;
      expect(','.allMatches(head), hasLength(1), reason: head);
      expect('('.allMatches(head), hasLength(')'.allMatches(head).length));
      final settled = _patternOf(head);
      final plain = RegExp(pattern);
      var hits = 0;
      for (var i = 0; i < 20000; i++) {
        final text = [
          for (var length = random.nextInt(8); length > 0; length--)
            letters[random.nextInt(i.isEven ? 3 : letters.length)],
        ].join();
        final fits = plain.hasMatch(text);
        if (fits) hits++;
        expect(settled.hasMatch(text), fits, reason: '$pattern on "$text"');
      }
      expect(hits, isPositive, reason: pattern);
    }
  });

  test('conditions within others are put the same way', () {
    expect(
      concordRuleHead(
        r'and,((PROCESS-NAME,Foo),(NOT,((NETWORK,udp))),(IP-CIDR,1.1.1.0/24,no-resolve))',
      ),
      r'AND,((PROCESS-NAME-REGEX,(?i)^Foo$),(NOT,((NETWORK,udp))),(IP-CIDR,1.1.1.0/24,no-resolve))',
    );
    expect(
      concordRuleHead(r'OR,((DOMAIN-REGEX,^(a|b){1,2}$),(DOMAIN,c.example))'),
      r'OR,((DOMAIN-REGEX,(?i)^(?:(?:(a|b)){1}(?:(?:(a|b))?){1})$),(DOMAIN,c.example))',
    );
  });

  test('the rest is left as it is', () {
    for (final head in const [
      'DOMAIN-KEYWORD,ads',
      'DOMAIN-SUFFIX,cn',
      'DOMAIN-WILDCARD,*.a.example',
      'IP-CIDR6,2001:db8::/32',
      'DST-PORT,443/8000-9000',
      'NETWORK,UDP',
      'RULE-SET,ads',
      'UID,1000',
    ]) {
      expect(concordRuleHead(head), head);
    }
  });

  test('the Core is given nothing it refuses a profile over', () {
    for (final head in const [
      'DSCP,46',
      'REMATCH-NAME,x',
      'NETWORK,ICMP',
      'SUB-RULE,(NETWORK,tcp)',
      'SCRIPT,x',
      'PASS',
      '',
      r'DOMAIN-REGEX,^(?!a)b$',
      r'DOMAIN-REGEX,(?<=a)b',
      r'DOMAIN-REGEX,(a)\1',
      r'DOMAIN-REGEX,a)',
      r'DOMAIN-REGEX,(a',
      'AND,((DSCP,46),(NETWORK,UDP))',
      'AND,NETWORK,UDP',
      'NOT,()',
      'NOT,((DOMAIN,a.example),(DOMAIN,b.example))',
      r'DOMAIN-REGEX,\p{Han}',
      r'DOMAIN-REGEX,a{2}{3}',
      r'DOMAIN-REGEX,[z-a]',
      r'DOMAIN-REGEX,*a',
      r'PROCESS-NAME-REGEX,\w{64}',
      'PROCESS-NAME,',
      'DOMAIN,',
      'DOMAIN-SUFFIX,.',
      'DOMAIN-KEYWORD,a(b',
      'IP-CIDR,192.0.2.0',
      'IP-CIDR,192.0.2.0/33',
      'IP-CIDR6,nothing',
      'IP-SUFFIX,192.0.2.1',
      'IP-ASN,AS13335',
      'DST-PORT,90-80',
      'DST-PORT,80/',
      'DST-PORT,65536',
      'UID,1000-2000',
      'UID,me',
      'AND,((DST-PORT,https),(NETWORK,UDP))',
    ]) {
      expect(concordRuleHead(head), isNull, reason: head);
    }
  });

  test('a rule that one Core or another takes is told from a broken one', () {
    for (final head in const [
      'DSCP,46',
      'DSCP,0-10/46',
      'UID,1000-2000/5',
      'REMATCH-NAME,x',
      'NETWORK,ICMP',
      'DOMAIN-REGEX,(?<=a)b',
      'DST-PORT,80-90/443',
      'IP-CIDR,2001:db8::/32',
      'AND,((DSCP,46),(NOT,((NETWORK,UDP))))',
    ]) {
      expect(isRuleHead(head), isTrue, reason: head);
    }
    for (final head in const [
      'MATCH',
      'SCRIPT,x',
      'SUB-RULE,(NETWORK,tcp)',
      'DOMAIN,',
      'DOMAIN,a.example\nb',
      'IP-CIDR,192.0.2.0',
      'DST-PORT,https',
      'UID,me',
      'AND,NETWORK,UDP',
      'AND,((SUB-RULE,x),(NETWORK,UDP))',
      'OR,((DOMAIN,a.example),(DST-PORT,bad))',
    ]) {
      expect(isRuleHead(head), isFalse, reason: head);
    }
  });
}
