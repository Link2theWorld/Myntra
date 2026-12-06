import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_ssh.dart';
import 'package:fl_clash/models/models.dart';

typedef PanelProxyResolver = String Function(Uri uri);

class PanelException implements Exception {
  const PanelException({this.status = 0, this.code = '', this.message = ''});

  const PanelException.notPanel() : this(code: notPanelCode);

  static const notPanelCode = 'not_panel';

  final int status;
  final String code;
  final String message;

  bool get isNotPanel => code == notPanelCode;

  @override
  String toString() => 'PanelException(HTTP $status, $code)';
}

enum PanelLineIssue { outdated, missing, refused, notApplied }

class PanelLineException implements Exception {
  const PanelLineException(this.issue, [this.message = '']);

  final PanelLineIssue issue;
  final String message;

  @override
  String toString() => 'PanelLineException(${issue.name})';
}

class PanelTokenMissingException implements Exception {
  const PanelTokenMissingException();

  @override
  String toString() => 'PanelTokenMissingException';
}

/// The panel presented [presented] instead of the certificate it was paired
/// with, or, with nothing pinned, one the system does not trust.
class PanelCertificateException implements Exception {
  const PanelCertificateException({required this.presented, this.pinned = ''});

  final String presented;
  final String pinned;

  bool get changed => pinned.isNotEmpty;

  @override
  String toString() => 'PanelCertificateException(changed: $changed)';
}

/// Pinned, it trusts no root, so only that certificate completes a handshake.
HttpClient panelHttpClient(
  String fingerprint, {
  void Function(String presented)? onRejected,
}) {
  final pinned = fingerprint.isNotEmpty;
  return HttpClient(
      context: pinned ? SecurityContext(withTrustedRoots: false) : null,
    )
    ..badCertificateCallback = (certificate, _, _) {
      final presented = certificateFingerprint(certificate.der);
      if (panelAcceptsCertificate(pinned: fingerprint, presented: presented)) {
        return true;
      }
      onRejected?.call(presented);
      return false;
    };
}

bool certificateMatchesPin(X509Certificate? certificate, String fingerprint) =>
    certificate != null &&
    certificateFingerprint(certificate.der) == fingerprint;

String panelPinFor(Iterable<PanelServer> servers, Uri uri) {
  PanelServer? covering;
  for (final server in servers) {
    if (server.isSsh) {
      continue;
    }
    if (panelCovers(server.url, uri) &&
        server.url.length > (covering?.url.length ?? -1)) {
      covering = server;
    }
  }
  return covering?.fingerprint ?? '';
}

typedef PanelSubscriptionPayload = ({
  Uint8List bytes,
  String? subscriptionUserInfo,
});

/// One Mintyx panel's HTTP API, reached directly or over an SSH tunnel.
class PanelApi {
  PanelApi({
    required this.url,
    required String token,
    required PanelProxyResolver findProxy,
    this.fingerprint = '',
    HttpClientAdapter? adapter,
  }) : _findProxy = findProxy,
       _sshSession = null,
       _panelAddress = null {
    _dio = _createDio('$url/', token);
    _dio.httpClientAdapter =
        adapter ??
        IOHttpClientAdapter(
          createHttpClient: _createHttpClient,
          validateCertificate: fingerprint.isEmpty ? null : _matchesPin,
        );
  }

  factory PanelApi.ssh({
    required String host,
    required int port,
    required String user,
    required String hostKey,
    required String privateKey,
    required String panelAddress,
    required String token,
    required PanelProxyResolver findProxy,
    PanelSshSession? session,
    HttpClientAdapter? adapter,
  }) {
    final address =
        PanelAddress.tryParse(panelAddress) ??
        (throw const PanelSshException(PanelSshIssue.invalidKey));
    final ownedSession =
        session ??
        (adapter == null
            ? PanelSshSession(
                host: host,
                port: port,
                user: user,
                hostKey: hostKey,
                privateKey: privateKey,
                findProxy: findProxy,
              )
            : null);
    final httpAdapter =
        adapter ??
        SshHttpClientAdapter(
          panelAddress: address,
          serverHost: normalizeSshHost(host) ?? host,
          session: ownedSession,
        );
    return PanelApi._ssh(
      url: 'http://${address.hostHeader}',
      token: token,
      findProxy: findProxy,
      panelAddress: address,
      sshSession: ownedSession,
      adapter: httpAdapter,
    );
  }

  PanelApi._ssh({
    required this.url,
    required String token,
    required PanelProxyResolver findProxy,
    required PanelAddress panelAddress,
    required PanelSshSession? sshSession,
    required HttpClientAdapter adapter,
  }) : fingerprint = '',
       _findProxy = findProxy,
       _panelAddress = panelAddress,
       _sshSession = sshSession {
    _dio = _createDio('$url/', token);
    _dio.httpClientAdapter = adapter;
  }

  final String url;
  final String fingerprint;
  final PanelProxyResolver _findProxy;
  final PanelAddress? _panelAddress;
  final PanelSshSession? _sshSession;
  late final Dio _dio;
  String? _rejected;

  static Dio _createDio(String baseUrl, String token) => Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: false,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 300,
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer $token',
        HttpHeaders.acceptHeader: 'application/json',
      },
    ),
  );

  HttpClient _createHttpClient() => panelHttpClient(
    fingerprint,
    onRejected: (presented) {
      _rejected = presented;
    },
  )..findProxy = _findProxy;

  bool _matchesPin(X509Certificate? certificate, String _, int _) =>
      certificateMatchesPin(certificate, fingerprint);

  Future<PanelStatus> status() async {
    final data = await _request('GET', 'api/status');
    return _parse(() => PanelStatus.fromJson(_object(data)));
  }

  Future<PanelEngine> engine() async {
    final data = await _request('GET', 'api/engine');
    return _parse(() => PanelEngine.fromJson(_object(data)));
  }

  Future<void> restartEngine() => _request('POST', 'api/engine/restart');

  Future<List<PanelLine>> lines() async {
    final data = _object(await _request('GET', 'api/lines'));
    return _parse(
      () => [
        for (final line in _list(data['lines']))
          PanelLine.fromJson(_object(line)),
      ],
    );
  }

  /// Every Mintyx answers a route it lacks through a catch-all whose message
  /// is the only thing telling it from a missing line.
  Future<void> setLineEnabled(int id, bool enabled) async {
    try {
      await _request('POST', 'api/lines/$id/${enabled ? 'enable' : 'disable'}');
    } on PanelException catch (e) {
      throw switch (e) {
        PanelException(isNotPanel: true) => e,
        PanelException(status: 404, message: 'no such endpoint') =>
          const PanelLineException(PanelLineIssue.outdated),
        PanelException(status: 404) => const PanelLineException(
          PanelLineIssue.missing,
        ),
        PanelException(status: 400 || 409) => PanelLineException(
          PanelLineIssue.refused,
          e.message,
        ),
        PanelException(status: 502) => PanelLineException(
          PanelLineIssue.notApplied,
          e.message,
        ),
        _ => e,
      };
    }
  }

  Future<List<PanelVisitor>> visitors() async {
    final data = _object(await _request('GET', 'api/clients'));
    return _parse(
      () => [
        for (final client in _list(data['clients']))
          PanelVisitor.fromJson(_object(client)),
      ],
    );
  }

  Future<void> setVisitorEnabled(int id, bool enabled) =>
      _request('POST', 'api/clients/$id/${enabled ? 'enable' : 'disable'}');

  Future<PanelSettings> settings() async {
    final data = await _request('GET', 'api/settings');
    return _parse(() => PanelSettings.fromJson(_object(data)));
  }

  Future<String> rawShareSubscriptionUrl(int visitorId) async {
    final data = _object(await _request('GET', 'api/clients/$visitorId/share'));
    final subscriptions = [
      for (final item in _list(data['subscriptions'])) _object(item),
    ];
    final chosen = subscriptions.firstWhere(
      (item) => item['format'] == 'myntra',
      orElse: () => subscriptions.isEmpty
          ? throw const PanelException.notPanel()
          : subscriptions.first,
    );
    final raw = '${chosen['url'] ?? ''}'.trim();
    if (raw.isEmpty) {
      throw const PanelException.notPanel();
    }
    return raw;
  }

  Future<String> subscriptionUrl(int visitorId) async {
    final raw = await rawShareSubscriptionUrl(visitorId);
    final shareUrl = panelSubscriptionUrl(url, raw);
    if (shareUrl == null) {
      throw const PanelException.notPanel();
    }
    return shareUrl;
  }

  Future<PanelSubscriptionPayload> fetchSubscription(
    String pathAndQuery,
  ) async {
    _rejected = null;
    try {
      final response = await _dio.get<List<int>>(
        pathAndQuery,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            HttpHeaders.authorizationHeader: null,
            HttpHeaders.acceptHeader: '*/*',
          },
        ),
      );
      final bytes = response.data;
      return (
        bytes: bytes is Uint8List
            ? bytes
            : Uint8List.fromList(bytes ?? const []),
        subscriptionUserInfo: response.headers.value('subscription-userinfo'),
      );
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  Future<Uri> openBrowserUrl() {
    if (_sshSession case final session?) {
      return session.openBrowserForward(_panelAddress!);
    }
    return Future.value(Uri.parse(url));
  }

  void close() {
    _dio.close(force: true);
    _sshSession?.close();
  }

  Future<Object?> _request(String method, String path, {Object? data}) async {
    _rejected = null;
    try {
      final response = await _dio.request<Object?>(
        path,
        data: data,
        options: Options(method: method),
      );
      return response.data;
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  Exception _translate(DioException e) {
    if (e.error case final PanelSshException ssh) {
      return ssh;
    }
    final rejected = _rejected;
    if (rejected != null) {
      return PanelCertificateException(
        presented: rejected,
        pinned: fingerprint,
      );
    }
    if (e.type == DioExceptionType.badCertificate) {
      return PanelCertificateException(presented: '', pinned: fingerprint);
    }
    final response = e.response;
    if (response == null) {
      return e;
    }
    final body = response.data;
    final error = body is Map ? body['error'] : null;
    if (error is! Map) {
      return PanelException(
        status: response.statusCode ?? 0,
        code: PanelException.notPanelCode,
      );
    }
    return PanelException(
      status: response.statusCode ?? 0,
      code: '${error['code'] ?? ''}',
      message: '${error['message'] ?? ''}',
    );
  }

  static T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on TypeError {
      throw const PanelException.notPanel();
    } on FormatException {
      throw const PanelException.notPanel();
    }
  }

  static Map<String, Object?> _object(Object? value) {
    if (value is Map) {
      return value.cast<String, Object?>();
    }
    throw const PanelException.notPanel();
  }

  static List<Object?> _list(Object? value) {
    if (value is List) {
      return value;
    }
    throw const PanelException.notPanel();
  }
}
