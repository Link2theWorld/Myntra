import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/desktop/helper/helper_answer.dart';
import 'package:fl_clash/desktop/helper/helper_client.dart';
import 'package:fl_clash/desktop/helper/helper_site.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

const _secret = '0123456789abcdef0123456789abcdef';
const _ping = 'GET /ping?coreSha256=c0de';
const _slow = NativeFailure(FailureKind.timedOut, 'helper.timed-out');
const _gone = NativeFailure(FailureKind.notReady, 'helper.not-there');

class _Files extends HelperFiles {
  Exception? unreadable;
  bool areSame = true;
  final List<String> compared = [];

  @override
  Future<String> coreHash(String path) async =>
      unreadable == null ? 'c0de' : throw unreadable!;

  @override
  Future<bool> isSame(String one, String other) async {
    compared.addAll([one, other]);
    return areSame;
  }
}

void main() {
  late FakeHelper helper;
  late _Files files;
  late List<String> log;

  HelperClient client([
    HelperSite site = const HelperSite.linux(
      folder: '/opt/myntra',
      core: '/opt/myntra/core',
    ),
  ]) => HelperClient(helper, site, log: log.add, files: files);

  void answer(
    String request,
    Object? body, {
    int status = 200,
    String? protocol = '7',
  }) => helper.replies[request] = (
    status: status,
    protocol: protocol,
    body: body is String ? body : json.encode(body),
  );

  setUp(() {
    helper = FakeHelper();
    files = _Files();
    log = [];
    answer(_ping, '/opt/myntra/MyntraConcordHelper\n');
  });

  tearDown(() => expect(log.join(), isNot(contains(_secret))));

  group('ready', () {
    test('when everything fits', () async {
      expect(await client().check(), HelperCheck.ready);
      expect(log, isEmpty);
    });

    test('on Windows in any case of letters', () async {
      const site = HelperSite.windows(
        folder: r'C:\Program Files\Myntra',
        core: '',
      );
      answer(
        _ping,
        r'c:\program files\myntra\myntraconcordhelper.EXE',
        protocol: '9',
      );
      expect(await client(site).check(), HelperCheck.ready);
    });

    test('on a Mac only with the Helper this app brought', () async {
      const site = HelperSite.macOS(bundled: '/app/helper', core: '');
      const installed =
          '/Library/Application Support/Myntra Concord/MyntraConcordHelper';
      answer(_ping, installed);
      expect(await client(site).check(), HelperCheck.ready);
      expect(files.compared, [installed, '/app/helper']);

      files.areSame = false;
      helper.calls.clear();
      expect(await client(site).check(), HelperCheck.installedCopyDiffers);
      expect(helper.calls, isEmpty);
    });
  });

  group('not ready', () {
    for (final (name, expected, arrange)
        in <(String, HelperCheck, void Function())>[
          (
            'after an update that is still to take hold',
            HelperCheck.otherProgram,
            () => answer(_ping, '/opt/myntra/MyntraConcordHelper (deleted)'),
          ),
          (
            'with the Helper of another copy',
            HelperCheck.otherProgram,
            () => answer(_ping, '/opt/other/MyntraConcordHelper'),
          ),
          (
            'with letters in another case',
            HelperCheck.otherProgram,
            () => answer(_ping, '/opt/Myntra/MyntraConcordHelper'),
          ),
          (
            'with an older version',
            HelperCheck.otherVersion,
            () =>
                answer(_ping, '/opt/myntra/MyntraConcordHelper', protocol: '6'),
          ),
          (
            'without a version',
            HelperCheck.otherVersion,
            () => answer(_ping, '', status: 400, protocol: null),
          ),
          (
            'with a core the Helper does not know',
            HelperCheck.coreUnknown,
            () => answer(_ping, {'code': 'coreSha256Mismatch'}, status: 409),
          ),
          for (final status in [400, 409, 500])
            (
              'after a $status',
              HelperCheck.refused,
              () => answer(_ping, 'no JSON', status: status),
            ),
          (
            'when it is not there',
            HelperCheck.unreachable,
            () => helper.replies.clear(),
          ),
          (
            'when it is slow',
            HelperCheck.unreachable,
            () => helper.failNext(_slow),
          ),
          (
            'when the core cannot be read',
            HelperCheck.coreUnreadable,
            () => files.unreadable = const FileSystemException('gone'),
          ),
        ]) {
      test(name, () async {
        arrange();
        expect(await client().check(quiet: true), expected);
        expect(log, isEmpty);
        arrange();
        expect(await client().check(), expected);
        expect(log.single, contains(expected.name));
      });
    }

    test('and nobody is asked about a core that cannot be read', () async {
      files.unreadable = const FileSystemException('gone');
      await client().check();
      expect(helper.calls, isEmpty);
    });

    test('once nobody wants to know any more', () async {
      helper.delay = const Duration(seconds: 30);
      final enough = Completer<void>();
      final check = client().check(until: enough.future);
      await pumpEventQueue();
      enough.complete();
      expect(await check, HelperCheck.unreachable);
      expect(log.single, contains('helper.cancelled'));
    });
  });

  group('starting the core', () {
    Future<int> start({bool isGuardUp = false}) => client().start(
      address: '/run/line',
      secret: _secret,
      isGuardUp: isGuardUp,
    );

    Matcher fails({
      required bool mayStartWithoutHelper,
      bool needsAdmin = false,
      Object? cause,
    }) => throwsA(
      isA<CoreStartFailure>()
          .having(
            (it) => it.mayStartWithoutHelper,
            'may start without',
            mayStartWithoutHelper,
          )
          .having((it) => it.needsAdmin, 'needs an administrator', needsAdmin)
          .having((it) => it.cause, 'cause', cause ?? anything),
    );

    const stop = 'POST /stop {"sessionId":"$_secret"}';

    setUp(
      () => answer('POST /stop', {
        'sessionId': _secret,
        'stopped': false,
        'reason': 'notRunning',
      }),
    );

    test('says where to call and what to know', () async {
      answer('POST /start', {'sessionId': _secret, 'pid': 42});
      expect(await start(), 42);
      expect(
        helper.calls.last,
        'POST /start ${json.encode({'address': '/run/line', 'sessionId': _secret})}',
      );
    });

    test('asks nothing of a Helper that is not ready', () async {
      answer(_ping, '/opt/myntra/MyntraConcordHelper', protocol: '6');
      await expectLater(
        start(),
        fails(mayStartWithoutHelper: true, cause: HelperCheck.otherVersion),
      );
      await expectLater(
        start(isGuardUp: true),
        fails(mayStartWithoutHelper: false, needsAdmin: true),
      );
      expect(helper.calls.toSet(), {_ping});
    });

    for (final code in ['coreVerificationFailed', 'processLaunchFailed']) {
      test('$code leaves the other way open', () async {
        answer('POST /start', {'code': code, 'message': ''}, status: 500);
        await expectLater(start(), fails(mayStartWithoutHelper: true));
        expect(helper.calls.last, stop);
        await expectLater(
          start(isGuardUp: true),
          fails(mayStartWithoutHelper: false, needsAdmin: true),
        );
      });
    }

    for (final (name, body, status) in [
      ('another refusal', {'code': 'busy'}, 409),
      ('a refusal without a word', '', 500),
      ('another secret', {'sessionId': 'x', 'pid': 42}, 200),
      ('no process', {'sessionId': _secret, 'pid': 0}, 200),
      ('no JSON', 'yes', 200),
    ]) {
      test('$name does not', () async {
        answer('POST /start', body, status: status);
        await expectLater(start(), fails(mayStartWithoutHelper: false));
        expect(helper.calls.last, stop);
      });
    }

    for (final failure in [_slow, _gone]) {
      test('${failure.code} does not, whatever stopping says', () async {
        final line = _Failing(helper, '/start', failure);
        answer('POST /stop', 'no JSON');
        final asked = HelperClient(
          line,
          const HelperSite.linux(folder: '/opt/myntra', core: ''),
          log: log.add,
          files: files,
        );
        await expectLater(
          asked.start(address: 'a', secret: _secret, isGuardUp: false),
          fails(mayStartWithoutHelper: false, cause: failure),
        );
        expect(helper.calls.last, stop);
        expect(log, hasLength(2));
      });
    }

    test('the secret is kept out of what a Helper repeats', () async {
      answer('POST /start', {
        'code': 'busy',
        'message': 'already runs $_secret',
      }, status: 409);
      await expectLater(
        start(),
        throwsA(
          isA<CoreStartFailure>().having(
            (it) => '$it',
            'text',
            contains('already runs the secret'),
          ),
        ),
      );
      expect(log.single, contains('already runs the secret'));
    });
  });

  group('stopping the core', () {
    Future<void> stopped(Object? body, {int status = 200}) {
      answer('POST /stop', body, status: status);
      return client().stop(_secret, pid: 42);
    }

    test('is done when it stopped, or did not run', () async {
      await stopped({'sessionId': _secret, 'stopped': true});
      await stopped({
        'sessionId': _secret,
        'stopped': false,
        'reason': 'notRunning',
      });
    });

    for (final (name, body) in [
      ('a reason next to success', {'stopped': true, 'reason': 'notRunning'}),
      ('another reason', {'stopped': false, 'reason': 'other'}),
      ('no reason', {'stopped': false}),
      ('no word of it', <String, Object?>{}),
    ]) {
      test('is not with $name', () async {
        await expectLater(
          stopped({'sessionId': _secret, ...body}),
          throwsA(garbledAnswer),
        );
      });
    }

    test('is not when the Helper looks after another core', () async {
      await expectLater(
        stopped({'code': 'conflict', 'reason': 'otherSession'}, status: 409),
        throwsA(
          isA<HelperRefusal>()
              .having((it) => it.status, 'status', 409)
              .having((it) => it.reason, 'reason', 'otherSession'),
        ),
      );
    });

    test('looks at the process when the Helper is gone', () async {
      helper.replies.clear();
      await client().stop(_secret, pid: 42);
      helper.running.add(42);
      await expectLater(
        client().stop(_secret, pid: 42),
        throwsA(isA<NativeFailure>()),
      );
      await expectLater(client().stop(_secret), throwsA(isA<NativeFailure>()));
    });
  });

  group('a refusal', () {
    HelperRefusal refusal(Object? body) =>
        HelperRefusal.of((status: 500, protocol: '7', body: json.encode(body)));

    test('has the number of the system, also from an older Helper', () {
      final blocked = refusal({
        'code': 'processLaunchFailed',
        'message': 'no',
        'details': {'osError': 1260},
      });
      expect((blocked.osError, blocked.isBlockedByWindows), (1260, true));
      final older = refusal({
        'code': 'processLaunchFailed',
        'message': 'blocked (os error 225)',
      });
      expect((older.osError, older.isBlockedByWindows), (225, true));
      final missing = refusal({
        'code': 'processLaunchFailed',
        'message': 'missing (os error 2)',
      });
      expect((missing.osError, missing.isBlockedByWindows), (2, false));
    });

    test('can be anything', () {
      for (final body in [
        null,
        1,
        'text',
        <Object>[],
        {'code': 1, 'details': 2},
      ]) {
        expect(refusal(body).status, 500);
      }
    });
  });

  test('the guard, updates and the log have their own ways', () async {
    answer('GET /guard/status', {'engaged': true});
    expect(await client().guardStatus(), {'engaged': true});
    answer('POST /guard/allow-direct', '', status: 204);
    expect(
      await client().guard(GuardAction.allowDirect, {'on': true}),
      isEmpty,
    );
    expect(helper.calls.last, 'POST /guard/allow-direct {"on":true}');
    answer('GET /update', {'state': 'idle'});
    expect(await client().updateStatus(), {'state': 'idle'});
    answer('POST /update', {'code': 'refused'}, status: 400);
    await expectLater(
      client().update({'path': '/x'}),
      throwsA(isA<HelperRefusal>()),
    );
    answer('GET /logs', 'one\ntwo');
    expect(await client().logs(), 'one\ntwo');
  });

  test('the TUN has no name unless the Helper gives one', () async {
    answer('GET /guard/tun', {'name': 'Ethernet 2'});
    expect(await client().freeTunName(), 'Ethernet 2');
    answer('GET /guard/tun', {'name': ''});
    await expectLater(client().freeTunName(), throwsA(garbledAnswer));
    answer('GET /guard/adapter', {'id': '{1}'});
    expect(await client().ownAdapterId(), '{1}');
    answer('GET /guard/adapter', {'code': 'busy'}, status: 500);
    await expectLater(client().ownAdapterId(), throwsA(isA<HelperRefusal>()));
  });
}

/// Fails for one path, and asks [_next] for the others.
final class _Failing implements HelperLine {
  _Failing(this._next, this._path, this._failure);

  final HelperLine _next;
  final String _path;
  final NativeFailure _failure;

  @override
  HelperCall send(
    String method,
    String path, {
    String? json,
    Duration connect = const Duration(milliseconds: 300),
    required Duration within,
  }) => path == _path
      ? FakeHelperCall(Future.error(_failure))
      : _next.send(method, path, json: json, within: within);

  @override
  Future<bool> isRunning(int pid) => _next.isRunning(pid);
}
