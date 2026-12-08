import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_panel.dart';

const _url = 'https://panel.example.com/mintyx';

class _Signer implements PanelKeyLogin {
  final signed = <String>[];

  @override
  String publicKey({required bool write}) => write ? 'hardware' : 'everyday';

  @override
  Future<String> sign(String message, {required bool write}) async {
    signed.add(publicKey(write: write));
    return 'signed(${publicKey(write: write)}:$message)';
  }
}

typedef _Seen = ({String method, String path, Map<String, dynamic> headers});

/// A panel that signs keys in as Mintyx does: a challenge, then a session
/// cookie for the key whose signature covers it.
class _KeyPanel implements HttpClientAdapter {
  final seen = <_Seen>[];
  final sessions = <String, String>{};
  var _next = 0;
  var challengeDelay = Duration.zero;

  /// Public keys the panel does not know.
  final unknown = <String>{};

  /// How many sign-ins to answer as if their challenge ran out.
  var expiredChallenges = 0;

  /// Answers every session check as signed out.
  var sessionsEnd = false;

  String? _cookieOf(Map<String, dynamic> headers) {
    final cookie = headers.entries
        .where((entry) => entry.key.toLowerCase() == 'cookie')
        .map((entry) => '${entry.value}')
        .firstOrNull;
    return cookie?.split('=').last;
  }

  ResponseBody _json(Object body, {int status = 200, String? cookie}) =>
      ResponseBody.fromString(
        json.encode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          HttpHeaders.dateHeader: [HttpDate.format(DateTime.now())],
          if (cookie != null)
            'set-cookie': ['mintyx_session=$cookie; Path=/; HttpOnly'],
        },
      );

  ResponseBody _unauthorized({String field = ''}) => _json({
    'error': {'code': 'unauthorized', 'message': '', 'field': field},
  }, status: 401);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null
        ? null
        : await requestStream.expand((chunk) => chunk).toList();
    final body = bytes == null ? null : json.decode(utf8.decode(bytes));
    final path = options.uri.path.replaceFirst('/mintyx/', '');
    seen.add((method: options.method, path: path, headers: options.headers));
    switch ('${options.method} $path') {
      case 'POST api/login/key/challenge':
        await Future<void>.delayed(challengeDelay);
        return _json({'challenge': 'c${_next++}'});
      case 'POST api/login/key':
        final request = body as Map;
        final publicKey = request['publicKey'] as String;
        if (expiredChallenges > 0) {
          expiredChallenges--;
          return _unauthorized(field: 'challenge');
        }
        if (unknown.contains(publicKey) ||
            request['signature'] !=
                'signed($publicKey:mintyx login key\n${request['challenge']})') {
          return _unauthorized();
        }
        final cookie = '$publicKey-${_next++}';
        sessions[cookie] = publicKey;
        return _json({
          'scope': publicKey == 'hardware' ? 'write' : 'read',
          'expiresAt': DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 5))
              .toIso8601String(),
        }, cookie: cookie);
      case 'GET api/session':
        final known =
            !sessionsEnd && sessions.containsKey(_cookieOf(options.headers));
        return _json({'needsSetup': false, 'username': known ? 'admin' : null});
    }
    final key = sessions[_cookieOf(options.headers)];
    if (key == null) {
      return _unauthorized();
    }
    if (options.method != 'GET' && key != 'hardware') {
      return _json({
        'error': {'code': 'forbidden', 'message': '', 'field': 'scope'},
      }, status: 403);
    }
    return _json(path == 'api/status' ? _status : <String, Object>{});
  }

  static const _status = {
    'lineCount': 1,
    'clientCount': 1,
    'activeClientCount': 1,
    'totalUp': 0,
    'totalDown': 0,
  };

  @override
  void close({bool force = false}) {}
}

void main() {
  late _KeyPanel panel;
  late _Signer signer;
  late PanelApi api;

  PanelApi client() => PanelApi(
    url: _url,
    token: '',
    keyLogin: signer,
    findProxy: (_) => 'DIRECT',
    adapter: panel,
  );

  setUp(() {
    PanelApi.resetKeySessions();
    panel = _KeyPanel();
    signer = _Signer();
    api = client();
  });

  test('reads sign in with the everyday key, changes with the other', () async {
    await api.status();
    await api.status();
    expect(signer.signed, ['everyday']);

    await api.restartEngine();
    await api.restartEngine();
    expect(signer.signed, ['everyday', 'hardware']);

    final calls = [
      for (final call in panel.seen)
        if (!call.path.startsWith('api/login')) call,
    ];
    for (final call in calls) {
      expect(
        call.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
    }
    final change = calls.lastWhere((call) => call.method == 'POST');
    expect(change.headers['X-Mintyx'], '1');
  });

  test('reads that start together sign in once', () async {
    panel.challengeDelay = const Duration(milliseconds: 20);
    await Future.wait([api.status(), api.status(), api.engine()]);
    expect(signer.signed, ['everyday']);
  });

  test('a session the panel ended signs in again, once', () async {
    await api.status();
    panel.sessions.clear();
    await api.status();
    expect(signer.signed, ['everyday', 'everyday']);
  });

  test('a new client keeps the sessions of the last', () async {
    await api.status();
    await client().status();
    expect(signer.signed, ['everyday']);
  });

  test('a key the panel refuses fails at once from then on', () async {
    panel.unknown.add('everyday');
    await expectLater(api.status(), throwsA(isA<PanelKeyRejectedException>()));
    final asked = panel.seen.length;

    await expectLater(
      client().status(),
      throwsA(isA<PanelKeyRejectedException>()),
    );
    expect(panel.seen, hasLength(asked));
    expect(signer.signed, ['everyday']);
  });

  test(
    'a challenge that ran out during the prompt is asked for again once',
    () async {
      panel.expiredChallenges = 1;
      await api.status();
      expect(signer.signed, ['everyday', 'everyday']);

      panel.expiredChallenges = 2;
      await expectLater(
        api.restartEngine(),
        throwsA(
          isA<PanelException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.field, 'field', 'challenge'),
        ),
      );
      await api.restartEngine();
      expect(signer.signed, [
        'everyday',
        'everyday',
        'hardware',
        'hardware',
        'hardware',
      ]);
    },
  );

  test('a session the panel ended is not handed to the admin pages', () async {
    final first = await api.keySession();
    panel.sessions.clear();

    final second = await api.keySession();
    expect(second.cookie, isNot(first.cookie));
    expect(signer.signed, ['hardware', 'hardware']);

    panel.sessionsEnd = true;
    await expectLater(
      api.keySession(),
      throwsA(isA<PanelSessionEndedException>()),
    );
    expect(signer.signed, ['hardware', 'hardware', 'hardware']);
  });

  test(
    'the admin pages get the session of the key that may change things',
    () async {
      final session = await api.keySession();
      expect(session.username, 'admin');
      expect(panel.sessions[session.cookie], 'hardware');
      await api.restartEngine();
      expect(signer.signed, ['hardware'], reason: 'the session is shared');
    },
  );

  test('a token is traded for keys with the token itself', () async {
    final adapter = _TokenPanel();
    final tokenApi = PanelApi(
      url: _url,
      token: fakePanelToken,
      findProxy: (_) => 'DIRECT',
      adapter: adapter,
    );
    final keys = await tokenApi.exchangeToken([
      (name: 'Myntra · mac', hardware: false, scope: 'read', publicKey: 'AAAA'),
      (name: 'Myntra · mac', hardware: true, scope: 'write', publicKey: 'BBBB'),
    ]);
    expect(keys.map((key) => key.id), [7, 8]);
    expect(keys.last.hardware, isTrue);
    expect(adapter.authorization, 'Bearer $fakePanelToken');
    expect(adapter.body, {
      'keys': [
        {
          'name': 'Myntra · mac',
          'algorithm': 'ed25519',
          'hardware': false,
          'scope': 'read',
          'publicKey': 'AAAA',
        },
        {
          'name': 'Myntra · mac',
          'algorithm': 'p256',
          'hardware': true,
          'scope': 'write',
          'publicKey': 'BBBB',
        },
      ],
    });
  });
}

class _TokenPanel implements HttpClientAdapter {
  Object? authorization;
  Object? body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    authorization = options.headers[HttpHeaders.authorizationHeader];
    final bytes = await requestStream!.expand((chunk) => chunk).toList();
    body = json.decode(utf8.decode(bytes));
    final keys = (body! as Map)['keys'] as List;
    return ResponseBody.fromString(
      json.encode([
        for (final (i, key) in keys.indexed)
          {
            'id': 7 + i,
            'name': (key as Map)['name'],
            'algorithm': key['algorithm'],
            'hardware': key['hardware'],
            'scope': key['scope'],
            'createdAt': '2026-12-08T00:00:00Z',
            'lastUsedAt': null,
          },
      ]),
      201,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
