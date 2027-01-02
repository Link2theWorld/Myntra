import 'package:fl_clash/common/punycode.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void expectSite(String text, String host, {String? site, String? main}) {
    final parsed = parseSiteAddress(text);
    expect(parsed.kind, SiteKind.site, reason: text);
    expect(parsed.host, host, reason: text);
    expect(parsed.site, site ?? host, reason: text);
    expect(parsed.main, main ?? site ?? host, reason: text);
    expect(parsed.isUsable, isTrue, reason: text);
    expect(isRuleSite(parsed.main), isTrue, reason: text);
    expect(isRuleSite(parsed.host), isTrue, reason: text);
  }

  void expectKind(String text, SiteKind kind, [String? host]) {
    final parsed = parseSiteAddress(text);
    expect(parsed.kind, kind, reason: text);
    if (host != null) {
      expect(parsed.host, host, reason: text);
    }
  }

  test('a link gives the site it opens', () {
    for (final text in [
      'https://www.example.com/a?b=1',
      'HTTPS://WWW.Example.COM:8443/',
      'view-source:https://www.example.com#top',
      '//www.example.com',
      'https://me:secret@www.example.com/@someone',
      '  www.example.com.  ',
      r'https://www.example.com\a',
      'ｗｗｗ．ｅｘａｍｐｌｅ．ｃｏｍ',
      'www。example。com',
    ]) {
      expectSite(text, 'www.example.com', site: 'example.com');
    }
    expectSite('example.com', 'example.com');
    expectSite('.example.com', 'example.com');
    expectSite('*.example.com', 'example.com');
    expectSite('+.example.com', 'example.com');
    expectSite('_sip.example.com', '_sip.example.com', main: 'example.com');
  });

  test('a site in other letters is taken in the form a rule needs', () {
    expectSite(
      'https://博客.例子.中国/文章',
      'xn--9krq6q.xn--fsqu00a.xn--fiqs8s',
      main: 'xn--fsqu00a.xn--fiqs8s',
    );
    expectSite('BÜCHER.example', 'xn--bcher-kva.example');
    expect(domainText('xn--fsqu00a.xn--fiqs8s'), '例子.中国');
  });

  test('the main domain is what somebody registered', () {
    expectSite('cdn.a.example.com', 'cdn.a.example.com', main: 'example.com');
    expectSite('a.b.example.co.uk', 'a.b.example.co.uk', main: 'example.co.uk');
    expectSite('m.example.com.cn', 'm.example.com.cn', main: 'example.com.cn');
    expectSite('www.gov.cn', 'www.gov.cn');
    expectSite('www.com', 'www.com');
  });

  test('a name on a shared host is its own main domain', () {
    for (final host in [
      'someone.github.io',
      'd111111abcdef8.cloudfront.net',
      'bucket.s3.eu-west-1.amazonaws.com',
      'bucket-125.cos.ap-beijing.myqcloud.com',
      'store.blob.core.windows.net',
      'www.github.io',
    ]) {
      expectSite(host, host);
    }
    expectSite(
      'www.someone.github.io',
      'www.someone.github.io',
      site: 'someone.github.io',
    );
  });

  test('only a domain of its own has a www', () {
    for (final domain in ['example.com', 'example.co.uk', 'xn--fiqs8s.cn']) {
      expect(wwwOf(domain), 'www.$domain');
    }
    for (final other in [
      'shop.example.com',
      'www.example.com',
      'co.uk',
      'github.io',
      'somebody.github.io',
      'a.pages.dev',
      'router.local',
      '203.0.113.7',
      '203.0.113.0/24',
    ]) {
      expect(wwwOf(other), isNull, reason: other);
    }
  });

  test('an address is taken and a block starts where it does', () {
    expectKind('http://203.0.113.7:8080/a', SiteKind.address, '203.0.113.7');
    expectKind('203.0.113.7/32', SiteKind.address, '203.0.113.7');
    expectKind('203.0.113.77/24', SiteKind.range, '203.0.113.0/24');
    expectKind('100.64.0.0/10', SiteKind.range, '100.64.0.0/10');
    expectKind('203.0.113.7/99', SiteKind.invalid);
    expectKind('203.0.113.700', SiteKind.invalid);
    expectKind('203.0.113', SiteKind.invalid);
    expect(isSiteAddress('203.0.113.0/24'), isTrue);
    expect(isSiteAddress('203.0.113.7'), isTrue);
    expect(isSiteAddress('example.com'), isFalse);
  });

  test('an IPv6 address is refused', () {
    for (final text in [
      '2001:db8::1',
      '[2001:db8::1]:443',
      'http://[2001:db8::1]/',
      '::1',
      '2001:db8::/32',
      '::ffff:203.0.113.7',
    ]) {
      expectKind(text, SiteKind.invalid);
    }
  });

  test('what is on the local network is told apart', () {
    for (final text in [
      'localhost',
      'http://localhost:3000',
      'nas.local',
      'router.lan',
      'app.internal',
      'printer.home.arpa',
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1:80',
      '192.168.1.1',
      '192.168.1.0/24',
      '169.254.169.254',
      '224.0.0.251',
      '255.255.255.255',
    ]) {
      expectKind(text, SiteKind.lan);
    }
  });

  test('what holds too many sites is told apart', () {
    expectKind('com', SiteKind.tooWide, 'com');
    expectKind('.cn', SiteKind.tooWide, 'cn');
    expectKind('co.uk', SiteKind.tooWide, 'co.uk');
    expectKind('com.cn', SiteKind.tooWide, 'com.cn');
    expectKind('0.0.0.0/0', SiteKind.tooWide, '0.0.0.0/0');
    expectKind('203.0.0.0/7', SiteKind.tooWide, '202.0.0.0/7');
  });

  test('what is no site is told apart', () {
    for (final text in [
      '',
      ' . ',
      'nas',
      '你好',
      'example com',
      'example..com',
      '-example.com',
      'exa,mple.com',
      'exa(mple).com',
      'about:blank',
      '1.2.3',
      '${'a' * 64}.com',
      '${List.filled(60, 'abcd').join('.')}.com',
    ]) {
      expectKind(text, SiteKind.invalid);
      expect(isRuleSite(text), isFalse, reason: text);
    }
  });

  test('a rule takes a site only as its lines need it', () {
    for (final site in [
      'www.example.com',
      'xn--fsqu00a.com',
      '203.0.113.7',
      '203.0.113.0/24',
    ]) {
      expect(isRuleSite(site), isTrue, reason: site);
    }
    for (final site in [
      'Example.com',
      'https://example.com',
      '*.example.com',
      '例子.com',
      'com',
      'nas.local',
      '192.168.1.1',
      '203.0.113.7/32',
      '203.0.113.7/24',
    ]) {
      expect(isRuleSite(site), isFalse, reason: site);
    }
  });

  test('a site that checks the address never goes direct', () {
    for (final domain in concordSafeguardedDomains) {
      for (final site in [domain, 'a.$domain']) {
        for (final exact in [true, false]) {
          expect(
            directRefusalOf(site, exact: exact),
            DirectRefusal.checksAddress,
            reason: site,
          );
        }
      }
    }
    expect(directRefusalOf('cloudflare.com', exact: false), isNull);
  });

  test('a host full of other sites goes direct one site at a time', () {
    for (final site in [
      'cloudfront.net',
      'github.io',
      'amazonaws.com',
      's3.eu-west-1.amazonaws.com',
      'core.windows.net',
    ]) {
      expect(
        directRefusalOf(site, exact: false),
        DirectRefusal.sharedHost,
        reason: site,
      );
      expect(directRefusalOf(site, exact: true), isNull, reason: site);
    }
    expect(directRefusalOf('someone.github.io', exact: false), isNull);
    expect(directRefusalOf('example.com', exact: false), isNull);
  });

  test('an address never goes direct', () {
    for (final site in ['203.0.113.7', '203.0.113.0/24']) {
      expect(
        directRefusalOf(site, exact: true),
        DirectRefusal.address,
        reason: site,
      );
    }
  });
}
