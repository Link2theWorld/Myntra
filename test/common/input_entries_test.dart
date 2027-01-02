import 'package:fl_clash/common/input_entries.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseListInput', () {
    test('splits on newlines and both comma widths', () {
      final parsed = parseListInput('a, b，c\r\nd\n\n e ');

      expect(parsed.entries, ['a', 'b', 'c', 'd', 'e']);
      expect(parsed.isValid, isTrue);
    });

    test('keeps spaces inside an item', () {
      final parsed = parseListInput('https://dns.google/dns-query#Proxy A');

      expect(parsed.entries, ['https://dns.google/dns-query#Proxy A']);
    });

    test('strips YAML sequence markers and quotes', () {
      final parsed = parseListInput("- 'geosite:cn'\n- \"+.lan\",\n- plain");

      expect(parsed.entries, ['geosite:cn', '+.lan', 'plain']);
    });

    test('keeps a rule line whole', () {
      final parsed = parseListInput(
        "DOMAIN-SUFFIX,lan,real-ip\n- 'rule-set,cn,fake-ip'\nMATCH,fake-ip\n"
        'a.com, b.com',
      );

      expect(parsed.entries, [
        'DOMAIN-SUFFIX,lan,real-ip',
        'rule-set,cn,fake-ip',
        'MATCH,fake-ip',
        'a.com',
        'b.com',
      ]);
    });

    test('merges duplicates', () {
      expect(parseListInput('a, b, a').entries, ['a', 'b']);
    });

    test('reports over-long items with their line', () {
      final parsed = parseListInput('ok\nfar-too-long\nfine', maxLength: 4);

      expect(parsed.entries, ['ok', 'fine']);
      expect(parsed.issues, [
        const InputIssue(
          line: 2,
          raw: 'far-too-long',
          kind: InputIssueKind.valueTooLong,
        ),
      ]);
      expect(parsed.isValid, isFalse);
    });

    test('reports items the caller refuses with their line', () {
      final parsed = parseListInput(
        '1.2.3.0/24\nbad, 10.0.0.0/8',
        isValid: (value) => value.contains('/'),
      );

      expect(parsed.entries, ['1.2.3.0/24', '10.0.0.0/8']);
      expect(parsed.issues, [
        const InputIssue(
          line: 2,
          raw: 'bad',
          kind: InputIssueKind.invalidValue,
        ),
      ]);
    });
  });

  group('parseUrlInput', () {
    bool isHttp(String url) => url.startsWith('https://');

    test('splits on lines and any whitespace, stripping YAML markup', () {
      final parsed = parseUrlInput(
        "https://a.com/x?q=1,2  https://b.com\r\n\n- 'https://c.com'\n",
        isValid: isHttp,
      );

      expect(parsed.entries, [
        'https://a.com/x?q=1,2',
        'https://b.com',
        'https://c.com',
      ]);
      expect(parsed.isValid, isTrue);
    });

    test('keeps spaces in a quoted YAML share link', () {
      const link = 'trojan://pass@example.com:443#Hong Kong 01';
      final parsed = parseUrlInput(
        "- '$link'\n- \"$link\",",
        isValid: (url) => url.startsWith('trojan://'),
      );

      expect(parsed.entries, [link]);
      expect(parsed.issues, isEmpty);
    });

    test('separately quoted links on one line stay separate', () {
      final parsed = parseUrlInput(
        '"socks5://one:1080" "socks5://two:1080"',
        isValid: (_) => true,
      );
      expect(parsed.entries, ['socks5://one:1080', 'socks5://two:1080']);
    });

    test('keeps a share link line whole', () {
      final parsed = parseUrlInput(
        'trojan://pass@example.com:443#Hong Kong 01\nhttps://a.com https://b.com',
        isValid: (_) => true,
      );

      expect(parsed.entries, [
        'trojan://pass@example.com:443#Hong Kong 01',
        'https://a.com',
        'https://b.com',
      ]);
    });

    test('merges duplicates', () {
      final parsed = parseUrlInput(
        'https://a.com\nhttps://b.com\nhttps://a.com',
        isValid: isHttp,
      );

      expect(parsed.entries, ['https://a.com', 'https://b.com']);
    });

    test('reports invalid urls with their line', () {
      final parsed = parseUrlInput(
        'https://a.com\nftp://b.com https://c.com',
        isValid: isHttp,
      );

      expect(parsed.entries, ['https://a.com', 'https://c.com']);
      expect(parsed.issues, [
        const InputIssue(
          line: 2,
          raw: 'ftp://b.com',
          kind: InputIssueKind.invalidUrl,
        ),
      ]);
    });
  });
}
