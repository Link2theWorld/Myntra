import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show DioException;
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';

void main() {
  late HttpServer server;
  late List<String?> names;
  late void Function(HttpRequest request, String name) answer;
  late Profile profile;
  final own = PackageInfo(
    appName: 'Myntra',
    packageName: 'com.follow.clash',
    version: '1.0.0',
    buildNumber: '1',
  );

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('profile_update');
    addTearDown(() => root.delete(recursive: true));
    await useAppPaths(root, protectHome: (_) async {});
    await mockPreferences();
    globalState.packageInfo = own;
    names = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final name = request.headers.value('user-agent')!;
      names.add(name);
      answer(request, name);
      await request.response.close();
    });
    final bindingOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    request
      ..attach(null)
      ..resetHttpClients();
    addTearDown(() {
      HttpOverrides.global = bindingOverrides;
      request.resetHttpClients();
    });
    profile = Profile.normal(
      url: 'http://user:word@127.0.0.1:${server.port}/sub',
    );
  });

  Future<Profile> update({String? Function(String content)? refuse}) =>
      profile.update(
        validate: (path, _) async {
          final content = await File(path).readAsString();
          return refuse?.call(content);
        },
      );

  Future<String> saved() async => (await profile.file).readAsString();

  test('a usable answer is asked for once, by the app\'s own name', () async {
    answer = (request, _) => request.response.write('nodes');

    final updated = await update();

    expect(names, [own.ua]);
    expect(await saved(), 'nodes');
    expect(updated.lastUpdateDate, isNotNull);
  });

  for (final (case_, answerOwn, refuse)
      in <
        (
          String,
          void Function(HttpResponse response),
          String? Function(String content)?,
        )
      >[
        (
          'a config the core refuses',
          (response) => response.write('other'),
          (content) => content == 'other' ? 'cannot unmarshal' : null,
        ),
        (
          'a web page',
          (response) => response.write('page'),
          (content) => content == 'page'
              ? throw const ProfileContentException(ProfileContentIssue.webPage)
              : null,
        ),
        (
          'a refusal',
          (response) => response.statusCode = HttpStatus.forbidden,
          null,
        ),
      ]) {
    test('$case_ is asked for once more by the known name', () async {
      answer = (request, name) {
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Basic ${base64Encode(utf8.encode('user:word'))}',
        );
        if (name == fallbackSubscriptionUa) {
          request.response
            ..headers.set('subscription-userinfo', 'upload=1; total=9')
            ..write('nodes');
        } else {
          answerOwn(request.response);
        }
      };

      final updated = await update(refuse: refuse);

      expect(names, [own.ua, fallbackSubscriptionUa]);
      expect(await saved(), 'nodes');
      expect(updated.subscriptionInfo?.total, 9);
    });
  }

  test('an error comes out once neither name works, and the saved file '
      'stays', () async {
    answer = (request, _) => request.response.write('nodes');
    await update();
    names.clear();

    await expectLater(
      update(refuse: (_) => 'cannot unmarshal'),
      throwsA(
        isA<MessageException>().having(
          (error) => error.message,
          'message',
          'cannot unmarshal',
        ),
      ),
    );

    expect(names, [own.ua, fallbackSubscriptionUa]);
    expect(await saved(), 'nodes');
  });

  test('a missing key or an unreachable server asks no second time', () async {
    answer = (request, _) => request.response.write('sealed');
    await expectLater(
      update(refuse: (_) => throw const AgeSecretKeyRequiredException()),
      throwsA(isA<AgeSecretKeyRequiredException>()),
    );
    expect(names, [own.ua]);

    names.clear();
    answer = (request, _) => request.response
        .detachSocket(writeHeaders: false)
        .then((socket) => socket.destroy());
    await expectLater(update(), throwsA(isA<DioException>()));
    expect(names.toSet(), {own.ua});
  });
}
