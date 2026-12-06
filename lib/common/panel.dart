import 'package:crypto/crypto.dart';

enum PanelLinkIssue { notPanelLink, url, token, fingerprint }

class PanelListSaveException implements Exception {
  const PanelListSaveException();

  @override
  String toString() => 'PanelListSaveException';
}

class PanelLinkException implements Exception {
  const PanelLinkException(this.issue);

  final PanelLinkIssue issue;

  @override
  String toString() => 'PanelLinkException(${issue.name})';
}

/// What a `myntra://panel` connection code carries.
class PanelPairing {
  const PanelPairing({
    required this.url,
    required this.token,
    required this.name,
    this.fingerprint = '',
  });

  static const scheme = 'myntra';
  static const host = 'panel';

  final String url;
  final String token;
  final String name;
  final String fingerprint;

  bool get isPlainHttp => isPlainHttpUrl(url);

  static bool isPanelLink(String text) {
    final uri = Uri.tryParse(text.trim());
    return uri != null && uri.isScheme(scheme) && uri.host == host;
  }

  static PanelPairing? tryParse(String text) {
    try {
      return parse(text);
    } on PanelLinkException {
      return null;
    }
  }

  static PanelPairing parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || !uri.isScheme(scheme) || uri.host != host) {
      throw const PanelLinkException(PanelLinkIssue.notPanelLink);
    }
    final query = uri.queryParameters;
    return fromFields(
      url: query['url'] ?? '',
      token: query['token'] ?? '',
      name: query['name'] ?? '',
      fingerprint: query['fp'] ?? '',
    );
  }

  static PanelPairing fromFields({
    required String url,
    required String token,
    String name = '',
    String fingerprint = '',
  }) {
    final base = normalizePanelUrl(url);
    if (base == null) {
      throw const PanelLinkException(PanelLinkIssue.url);
    }
    final secret = token.trim();
    if (!isPanelToken(secret)) {
      throw const PanelLinkException(PanelLinkIssue.token);
    }
    final pin = fingerprint.trim().isEmpty
        ? ''
        : normalizeFingerprint(fingerprint);
    if (pin == null) {
      throw const PanelLinkException(PanelLinkIssue.fingerprint);
    }
    final label = name.trim();
    return PanelPairing(
      url: base,
      token: secret,
      name: label.isEmpty ? Uri.parse(base).host : label,
      fingerprint: Uri.parse(base).isScheme('https') ? pin : '',
    );
  }
}

final _token = RegExp(r'^mtx_[A-Za-z0-9_-]{16,}$');
final _fingerprint = RegExp(r'^[0-9a-f]{64}$');

bool isPanelToken(String value) => _token.hasMatch(value);

bool isPlainHttpUrl(String url) =>
    Uri.tryParse(url.trim())?.isScheme('http') ?? false;

/// The panel's base URL without a trailing slash, or null when it is not one.
String? normalizePanelUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      !(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return uri.replace(path: path).toString();
}

String? normalizeFingerprint(String raw) {
  final value = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s:]'), '');
  return _fingerprint.hasMatch(value) ? value : null;
}

String certificateFingerprint(List<int> der) => sha256.convert(der).toString();

/// Same scheme, host and port as [panelUrl], and within its path.
bool panelCovers(String panelUrl, Uri uri) {
  final panel = Uri.tryParse(panelUrl);
  if (panel == null ||
      !uri.isScheme(panel.scheme) ||
      uri.host != panel.host ||
      uri.port != panel.port) {
    return false;
  }
  final prefix = panel.pathSegments.where((segment) => segment.isNotEmpty);
  final segments = uri.pathSegments;
  return prefix.length <= segments.length &&
      prefix.indexed.every((item) => segments[item.$1] == item.$2);
}

/// Pairs of hex digits joined by colons, as certificate viewers show them.
String formatFingerprint(String fingerprint) => [
  for (var i = 0; i + 2 <= fingerprint.length; i += 2)
    fingerprint.substring(i, i + 2),
].join(':').toUpperCase();

/// Whether to finish a handshake the system trust store refused.
bool panelAcceptsCertificate({
  required String pinned,
  required String presented,
}) => pinned.isNotEmpty && pinned == presented;

/// [shareUrl] as the panel names it, asking for the Myntra format. A panel
/// that infers its own address loses the path prefix it is served under.
String? panelSubscriptionUrl(String panelUrl, String shareUrl) {
  final panel = Uri.parse(panelUrl);
  var share = Uri.tryParse(shareUrl.trim());
  if (share == null ||
      !(share.isScheme('http') || share.isScheme('https')) ||
      share.host.isEmpty) {
    return null;
  }
  final prefix = panel.path;
  if (prefix.isNotEmpty &&
      share.origin == panel.origin &&
      !share.path.startsWith('$prefix/')) {
    share = share.replace(path: '$prefix${share.path}');
  }
  return share
      .replace(queryParameters: {...share.queryParameters, 'format': 'myntra'})
      .toString();
}
