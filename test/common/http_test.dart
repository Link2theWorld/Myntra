import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/http.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/self_signed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer buildContainer({
    bool running = true,
    String? currentSsid,
    List<String> excludeSSIDs = const [],
    int mixedPort = 7890,
  }) {
    final container = ProviderContainer(
      overrides: [excludeSSIDsProvider.overrideWithValue(excludeSSIDs)],
    );
    addTearDown(container.dispose);
    container.read(runTimeProvider.notifier).value = running ? 1 : null;
    container.read(currentSSIDProvider.notifier).value = currentSsid;
    container.read(patchClashConfigProvider.notifier).value =
        const PatchClashConfig().copyWith(mixedPort: mixedPort);
    return container;
  }

  final remote = Uri.parse('https://example.com/path');

  test('a Concord backend with no ready session refuses the route', () async {
    final core = CoreController.concord('not-launched');
    addTearDown(core.close);
    final container = ProviderContainer(
      overrides: [coreHandlerProvider.overrideWithValue(core)],
    );
    addTearDown(container.dispose);
    for (final running in [false, true]) {
      container.read(runTimeProvider.notifier).value = running ? 1 : null;
      for (final target in [remote, Uri.parse('http://localhost:8080/')]) {
        expect(
          () => FlClashHttpOverrides.findProxyFor(container, target),
          throwsA(isA<HttpException>()),
        );
      }
    }
  });

  test('the standard edition always has a route', () {
    for (final running in [false, true]) {
      expect(
        FlClashHttpOverrides.noRouteFor(buildContainer(running: running).read),
        isNull,
      );
    }
  });

  test('loopback traffic always bypasses the proxy', () {
    final container = buildContainer();

    expect(
      FlClashHttpOverrides.findProxyFor(
        container,
        Uri.parse('http://$localhost:9090/ui'),
      ),
      'DIRECT',
    );
  });

  test('routes through the mixed port while the core is running', () {
    final container = buildContainer(mixedPort: 7891);

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7891',
    );
  });

  test(
    'uses DIRECT on standard desktop when local port is closed and TUN is active',
    () {
      final guarded = buildContainer(mixedPort: 7891);
      guarded.read(coreGuardStateProvider.notifier).value =
          GuardState.protected;
      expect(
        FlClashHttpOverrides.findProxyFor(guarded, remote),
        system.isDesktop ? 'DIRECT' : 'PROXY localhost:7891',
      );

      final tunOn = buildContainer(mixedPort: 7891);
      tunOn.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
      expect(
        FlClashHttpOverrides.findProxyFor(tunOn, remote),
        system.isDesktop ? 'DIRECT' : 'PROXY localhost:7891',
      );

      tunOn
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith(localPort: true));
      expect(
        FlClashHttpOverrides.findProxyFor(tunOn, remote),
        'PROXY localhost:7891',
      );
    },
  );

  test('carries credentials when local authentication is enabled', () {
    final container = buildContainer();
    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(
          authentication: const AuthenticationProps(
            enable: true,
            username: 'user',
            password: 'pass',
          ),
        );

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY user:pass@localhost:7890',
    );

    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(
          authentication: const AuthenticationProps(
            enable: false,
            username: 'user',
          ),
        );
    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7890',
    );
  });

  test('bypasses the proxy when the core is not running', () {
    final container = buildContainer(running: false);

    expect(FlClashHttpOverrides.findProxyFor(container, remote), 'DIRECT');
  });

  test('bypasses the proxy on an excluded SSID', () {
    final container = buildContainer(
      currentSsid: 'Office Wi-Fi',
      excludeSSIDs: const ['Office Wi-Fi'],
    );

    expect(FlClashHttpOverrides.findProxyFor(container, remote), 'DIRECT');
  });

  test('keeps proxying when the current SSID is not excluded', () {
    final container = buildContainer(
      currentSsid: 'Home Wi-Fi',
      excludeSSIDs: const ['Office Wi-Fi'],
    );

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7890',
    );
  });

  test('an untrusted certificate is refused, whatever was once set', () async {
    final server = await bindSelfSigned();
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());
    final container = buildContainer(running: false);
    container.read(appSettingProvider.notifier).value =
        AppSettingProps.fromJson(const {'checkCertificate': false});
    final client = HttpOverrides.runWithHttpOverrides(
      HttpClient.new,
      FlClashHttpOverrides(container),
    );
    addTearDown(() => client.close(force: true));

    await expectLater(
      client.getUrl(Uri.parse('https://127.0.0.1:${server.port}/')),
      throwsA(isA<HandshakeException>()),
    );
  });
}
