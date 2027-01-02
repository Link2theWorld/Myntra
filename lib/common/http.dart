import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class FlClashHttpOverrides extends HttpOverrides {
  final ProviderContainer _container;

  FlClashHttpOverrides(this._container);

  static const _coreRootsAsset =
      'core/Clash.Meta/component/ca/ca-certificates.crt';

  /// The bundle the core embeds; only release CI fills it.
  static Future<void> trustCoreRoots() async {
    try {
      final data = await rootBundle.load(_coreRootsAsset);
      if (data.lengthInBytes == 0) return;
      SecurityContext.defaultContext.setTrustedCertificatesBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (e) {
      commonPrint.log(
        'trustCoreRoots error ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  static String findProxyFor(ProviderContainer container, Uri url) {
    return findProxyForReader(container.read, url);
  }

  /// [direct]: the servers this one request may show the user's real IP.
  static String findProxyForReader(
    ProviderReader read,
    Uri url, {
    List<Uri> direct = const [],
  }) {
    final core = read(coreHandlerProvider);
    if (!core.isConcord && url.host == localhost) {
      return 'DIRECT';
    }
    if (core.isConcord || core.hostOwnsTun) {
      final reason = noRouteFor(read);
      if (reason == null) {
        return core.isConcord
            ? switch (core.concordMixedPort) {
                final port? => _proxyForPort(read, '127.0.0.1', port),
                null => 'DIRECT',
              }
            : _proxyForMixedPort(read);
      }
      if (reason != NoRoute.stopped || direct.isEmpty) {
        throw NoRouteException(reason);
      }
      if (!direct.any((server) => _isServedBy(server, url))) {
        throw const NoRouteException(NoRoute.redirected);
      }
      return 'DIRECT';
    }
    if (!read(isStartProvider)) return 'DIRECT';
    if (read(localPortClosedProvider) &&
        (read(coreGuardStateProvider) == GuardState.protected ||
            read(authorizedTunEnableProvider) ==
                TunAuthorizationState.authorized)) {
      return 'DIRECT';
    }
    return _proxyForMixedPort(read);
  }

  /// Null while the app's own requests have a way out.
  static NoRoute? noRouteFor(ProviderReader read) {
    final core = read(coreHandlerProvider);
    if (core.hostOwnsTun) return _noRouteOnPhone(read);
    if (!core.isConcord) return null;
    final guard = read(coreGuardStateProvider);
    if (read(isStartProvider)) {
      if (core.concordMixedPort != null || core.concordTunnelsTraffic) {
        return null;
      }
      return switch (guard) {
        GuardState.blocked || GuardState.exposed => NoRoute.guarded,
        GuardState.off || GuardState.protected => NoRoute.starting,
      };
    }
    if (read(strictHoldsProvider) && !read(strictOpenedProvider)) {
      return NoRoute.strict;
    }
    if (guard != GuardState.off) return NoRoute.guarded;
    return read(runHeldProvider) ? NoRoute.held : NoRoute.stopped;
  }

  static NoRoute? _noRouteOnPhone(ProviderReader read) {
    if (read(runRecoveryProvider).phase != RecoveryPhase.none) {
      return NoRoute.held;
    }
    if (read(coreGuardStateProvider) == GuardState.blocked) {
      return NoRoute.guarded;
    }
    if (!read(isStartProvider) || read(safeModeProvider)) {
      return NoRoute.stopped;
    }
    return read(serviceStartingProvider) ? NoRoute.starting : null;
  }

  static bool _isServedBy(Uri server, Uri url) {
    if (url.host != server.host) return false;
    final upgraded =
        server.isScheme('http') &&
        server.port == 80 &&
        url.isScheme('https') &&
        url.port == 443;
    return upgraded || url.scheme == server.scheme && url.port == server.port;
  }

  static String _proxyForMixedPort(ProviderReader read) => _proxyForPort(
    read,
    'localhost',
    read(patchClashConfigProvider.select((state) => state.mixedPort)),
  );

  static String _proxyForPort(ProviderReader read, String host, int port) {
    final authentication = read(
      networkSettingProvider.select((state) => state.authentication),
    );
    final credentials = authentication.credentials;
    final userInfo = credentials.isNotEmpty ? '${credentials.first}@' : '';
    return 'PROXY $userInfo$host:$port';
  }

  static bool _refuseCertificate(
    X509Certificate certificate,
    String host,
    int port,
  ) {
    commonPrint.log(
      'untrusted certificate for $host:$port issued by ${certificate.issuer}',
      logLevel: LogLevel.warning,
    );
    return false;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback = _refuseCertificate;
    client.findProxy = (url) => findProxyFor(_container, url);
    return client;
  }
}
