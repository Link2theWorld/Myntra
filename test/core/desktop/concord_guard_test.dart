import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/core/desktop/concord_guard.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

const _off = {
  'state': 'off',
  'paused': false,
  'wsl': null,
  'wsl_pinned_at': null,
  'strict': false,
  'installed': false,
  'foreign': false,
  'lan': [],
};

const _protected = {
  'state': 'protected',
  'paused': false,
  'wsl': 'covered',
  'wsl_pinned_at': 123,
  'strict': true,
  'installed': true,
  'foreign': true,
  'lan': ['192.168.1.0/24'],
  'refused': ['10.0.0.0/8'],
};

ConcordGuardClient _client(
  void Function(RequestOptions, RequestInterceptorHandler) onRequest,
) {
  final dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: onRequest));
  return ConcordGuardClient(
    helper: HelperClient(dio: dio, baseUrl: 'http://localhost:47890'),
  );
}

void main() {
  test(
    'maps all guard operations to their helper routes and JSON bodies',
    () async {
      final requests = <List<Object?>>[];
      final client = _client((options, handler) {
        requests.add([options.method, options.uri.path, options.data]);
        handler.resolve(
          Response<Object?>(
            requestOptions: options,
            statusCode: 200,
            data: _protected,
          ),
        );
      });

      final status = await client.status();
      expect(status.state, GuardState.protected);
      expect(status.wsl, 'covered');
      expect(status.wslPinnedAt, 123);
      expect(status.strict, isTrue);
      expect(status.installed, isTrue);
      expect(status.lan, ['192.168.1.0/24']);
      expect(status.refused, ['10.0.0.0/8']);
      expect(status.paused, isFalse);
      await client.engage(
        tunInterface: 'Myntra',
        lan: status.lan,
        strict: true,
      );
      await client.pause();
      await client.hold(status.lan);
      expect((await client.checkLan(const [])).refused, ['10.0.0.0/8']);
      await client.strict(const []);
      await client.allowDirect();

      expect(requests, [
        ['GET', '/guard/status', null],
        [
          'POST',
          '/guard/engage',
          {
            'tun_interface': 'Myntra',
            'lan': ['192.168.1.0/24'],
            'strict': true,
          },
        ],
        ['POST', '/guard/pause', <String, Object?>{}],
        [
          'POST',
          '/guard/hold',
          {
            'lan': ['192.168.1.0/24'],
          },
        ],
        [
          'POST',
          '/guard/lan',
          {'lan': <String>[]},
        ],
        [
          'POST',
          '/guard/strict',
          {'lan': <String>[]},
        ],
        ['POST', '/guard/allow-direct', <String, Object?>{}],
      ]);
    },
  );

  test('tells the adapter of this Core only where a Helper does', () async {
    const id = '{01020304-0506-4708-890A-0B0C0D0E0F10}';
    Future<String?> told(Object? body, [int status = 200]) =>
        _client((options, handler) {
          expect(options.method, 'GET');
          expect(options.uri.path, '/guard/adapter');
          final response = Response<Object?>(
            requestOptions: options,
            statusCode: status,
            data: body,
          );
          if (status == 200) return handler.resolve(response);
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: options,
              response: response,
            ),
          );
        }).ownAdapter();

    expect(await told({'id': id}), id);
    for (final body in [
      {'id': ''},
      {'id': 7},
      <String, Object?>{},
      'text',
      null,
    ]) {
      expect(await told(body), isNull, reason: '$body');
    }
    expect(await told({'code': 'notFound', 'message': ''}, 404), isNull);
    expect(await told({'code': 'guardUnsupported', 'message': ''}, 501), null);
    expect(
      await _client(
        (options, handler) => handler.reject(
          DioException.connectionError(requestOptions: options, reason: 'gone'),
        ),
      ).ownAdapter(),
      isNull,
    );
  });

  testWidgets('a Helper that does not answer holds up nobody', (tester) async {
    String? id = 'not asked';
    unawaited(_client((_, _) {}).ownAdapter().then((value) => id = value));
    await tester.pump(const Duration(seconds: 3));
    expect(id, isNull);
  });

  test('accepts off status with no WSL data or LAN prefixes', () {
    final status = ConcordGuardStatus.fromJson(_off);
    expect(status.state, GuardState.off);
    expect(status.wsl, isNull);
    expect(status.wslPinnedAt, isNull);
    expect(status.lan, isEmpty);
    expect(status.refused, isEmpty);
  });

  test('rejects unknown guard states and malformed status fields', () {
    for (final body in [
      {..._off, 'state': 'unknown'},
      {
        ..._off,
        'lan': [false],
      },
      {..._off, 'wsl_pinned_at': '123'},
      <String, Object?>{},
    ]) {
      expect(
        () => ConcordGuardStatus.fromJson(body),
        throwsA(
          isA<HelperException>().having(
            (error) => error.code,
            'code',
            'invalidResponse',
          ),
        ),
      );
    }
  });

  test(
    'keeps the helper refusal code when a strict guard refuses pause',
    () async {
      final client = _client((options, handler) {
        handler.reject(
          DioException.badResponse(
            statusCode: 403,
            requestOptions: options,
            response: Response<Object?>(
              requestOptions: options,
              statusCode: 403,
              data: {'code': 'guardRefused', 'message': 'strict'},
            ),
          ),
        );
      });
      await expectLater(
        client.pause(),
        throwsA(
          isA<HelperException>().having(
            (error) => error.code,
            'code',
            'guardRefused',
          ),
        ),
      );
    },
  );
}
