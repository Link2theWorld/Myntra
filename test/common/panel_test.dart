import 'package:fl_clash/common/diagnostics.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = 'mtx_Q2hhbmdlTWVJbkNsZWFyVGV4dE5ldmVyX0V2ZXI';
const _fingerprint =
    '953b97fe2f80a558c7ef912af0fd44f1d9f87c43185b6c5f5ac11b9ebb180051';

String _code({
  String? url = 'https%3A%2F%2Fpanel.example.com%3A8443%2Fmintyx',
  String? token = _token,
  String? name = '%E4%B8%9C%E4%BA%AC',
  String? fp,
}) {
  final query = [
    if (url != null) 'url=$url',
    if (token != null) 'token=$token',
    if (name != null) 'name=$name',
    if (fp != null) 'fp=$fp',
  ].join('&');
  return 'myntra://panel?$query';
}

Matcher _issue(PanelLinkIssue issue) =>
    throwsA(isA<PanelLinkException>().having((e) => e.issue, 'issue', issue));

void main() {
  group('PanelPairing.parse', () {
    test('reads a full connection code', () {
      final pairing = PanelPairing.parse(_code(fp: _fingerprint));
      expect(pairing.url, 'https://panel.example.com:8443/mintyx');
      expect(pairing.token, _token);
      expect(pairing.name, '东京');
      expect(pairing.fingerprint, _fingerprint);
      expect(pairing.isPlainHttp, isFalse);
    });

    test('trims surrounding space and a trailing slash', () {
      final pairing = PanelPairing.parse(
        '  ${_code(url: 'https%3A%2F%2Fpanel.example.com%2Fmintyx%2F')}\n',
      );
      expect(pairing.url, 'https://panel.example.com/mintyx');
    });

    test('names the panel by its host when the code has no name', () {
      expect(PanelPairing.parse(_code(name: null)).name, 'panel.example.com');
      expect(PanelPairing.parse(_code(name: '%20')).name, 'panel.example.com');
    });

    test('takes a fingerprint written with colons in upper case', () {
      final colons = [
        for (var i = 0; i < 64; i += 2) _fingerprint.substring(i, i + 2),
      ].join(':').toUpperCase();
      expect(PanelPairing.parse(_code(fp: colons)).fingerprint, _fingerprint);
    });

    test('leaves a plain http panel unpinned', () {
      final pairing = PanelPairing.parse(
        _code(url: 'http%3A%2F%2F203.0.113.7%3A8080', fp: _fingerprint),
      );
      expect(pairing.isPlainHttp, isTrue);
      expect(pairing.fingerprint, isEmpty);
    });

    test('reads schemes in any case', () {
      final plain = PanelPairing.parse(
        _code(url: 'HTTP%3A%2F%2F203.0.113.7%3A8080', fp: _fingerprint),
      );
      expect(plain.url, 'http://203.0.113.7:8080');
      expect(plain.isPlainHttp, isTrue);
      expect(plain.fingerprint, isEmpty);

      final pinned = PanelPairing.parse(
        _code(
          url: 'HTTPS%3A%2F%2FPanel.Example.com',
          fp: _fingerprint,
        ).replaceFirst('myntra://panel', 'MYNTRA://PANEL'),
      );
      expect(pinned.url, 'https://panel.example.com');
      expect(pinned.isPlainHttp, isFalse);
      expect(pinned.fingerprint, _fingerprint);

      expect(isPlainHttpUrl(' HtTp://203.0.113.7 '), isTrue);
      expect(isPlainHttpUrl('https://203.0.113.7'), isFalse);
    });

    test('refuses a link that is not a panel code', () {
      expect(
        () => PanelPairing.parse('myntra://install-config?url=https://a.b'),
        _issue(PanelLinkIssue.notPanelLink),
      );
      expect(
        () => PanelPairing.parse('clash://panel?url=https://a.b'),
        _issue(PanelLinkIssue.notPanelLink),
      );
      expect(
        () => PanelPairing.parse('not a link'),
        _issue(PanelLinkIssue.notPanelLink),
      );
    });

    test('refuses a missing or unusable address', () {
      expect(
        () => PanelPairing.parse(_code(url: null)),
        _issue(PanelLinkIssue.url),
      );
      for (final url in [
        'ftp%3A%2F%2Fpanel.example.com',
        'panel.example.com',
        'https%3A%2F%2Fuser%3Apass%40panel.example.com',
        'https%3A%2F%2Fpanel.example.com%2F%3Fa%3Db',
      ]) {
        expect(
          () => PanelPairing.parse(_code(url: url)),
          _issue(PanelLinkIssue.url),
          reason: url,
        );
      }
    });

    test('refuses a missing or malformed token', () {
      expect(
        () => PanelPairing.parse(_code(token: null)),
        _issue(PanelLinkIssue.token),
      );
      for (final token in ['abc', 'mtx_', 'mtx_short', 'mtx_has%20space']) {
        expect(
          () => PanelPairing.parse(_code(token: token)),
          _issue(PanelLinkIssue.token),
          reason: token,
        );
      }
    });

    test('refuses a fingerprint that is not 64 hex digits', () {
      for (final fp in [
        _fingerprint.substring(1),
        '${_fingerprint}00',
        'z${_fingerprint.substring(1)}',
      ]) {
        expect(
          () => PanelPairing.parse(_code(fp: fp)),
          _issue(PanelLinkIssue.fingerprint),
          reason: fp,
        );
      }
    });

    test('tryParse answers null instead of throwing', () {
      expect(PanelPairing.tryParse(_code(token: null)), isNull);
      expect(PanelPairing.tryParse(_code()), isNotNull);
    });

    test('never shows the token in its description', () {
      final pairing = PanelPairing.parse(_code());
      expect('$pairing', isNot(contains(_token)));
      expect(
        '${const PanelLinkException(PanelLinkIssue.token)}',
        isNot(contains('mtx_')),
      );
    });
  });

  group('fingerprints', () {
    test('hash the certificate DER as lowercase hex', () {
      expect(
        certificateFingerprint(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('show as colon-separated pairs', () {
      expect(formatFingerprint(_fingerprint), startsWith('95:3B:97:FE:'));
      expect(formatFingerprint(_fingerprint).split(':'), hasLength(32));
    });
  });

  group('panelAcceptsCertificate', () {
    test('accepts only the pinned certificate', () {
      expect(
        panelAcceptsCertificate(pinned: _fingerprint, presented: _fingerprint),
        isTrue,
      );
      expect(
        panelAcceptsCertificate(pinned: _fingerprint, presented: 'a' * 64),
        isFalse,
      );
    });

    test('accepts nothing the system refused when nothing is pinned', () {
      expect(
        panelAcceptsCertificate(pinned: '', presented: _fingerprint),
        isFalse,
      );
      expect(panelAcceptsCertificate(pinned: '', presented: ''), isFalse);
    });
  });

  group('panelSubscriptionUrl', () {
    const panel = 'https://panel.example.com:8443/mintyx';

    test('asks for the Myntra format', () {
      expect(
        panelSubscriptionUrl(
          panel,
          'https://sub.example.com/sub/abc?format=mihomo',
        ),
        'https://sub.example.com/sub/abc?format=myntra',
      );
      expect(
        panelSubscriptionUrl(panel, 'https://sub.example.com/sub/abc'),
        'https://sub.example.com/sub/abc?format=myntra',
      );
    });

    test('restores the path prefix a panel lost inferring its address', () {
      expect(
        panelSubscriptionUrl(panel, 'https://panel.example.com:8443/sub/abc'),
        'https://panel.example.com:8443/mintyx/sub/abc?format=myntra',
      );
      expect(
        panelSubscriptionUrl(
          panel,
          'https://panel.example.com:8443/mintyx/sub/abc',
        ),
        'https://panel.example.com:8443/mintyx/sub/abc?format=myntra',
      );
    });

    test('refuses what is not a web address', () {
      expect(panelSubscriptionUrl(panel, 'vless://abc@host:443'), isNull);
      expect(panelSubscriptionUrl(panel, '/sub/abc'), isNull);
    });
  });

  group('token redaction', () {
    test('keeps only the prefix of a panel token', () {
      expect(
        redactPanelTokens('Authorization: Bearer $_token, then $_token.'),
        'Authorization: Bearer mtx_…, then mtx_….',
      );
      expect(redactPanelTokens('nothing here'), 'nothing here');
    });

    test('takes the token out of a diagnostics export', () {
      final redacted = redactDiagnostics(
        'pair ${_code(fp: _fingerprint)} failed\nheader Bearer $_token',
      );
      expect(redacted, isNot(contains(_token)));
      expect(redacted, isNot(contains(_token.substring(4))));
    });
  });
}
