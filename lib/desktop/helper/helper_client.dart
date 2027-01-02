import 'dart:convert';

import 'package:myntra_native/myntra_native.dart';

import 'helper_answer.dart';
import 'helper_site.dart';

enum HelperCheck {
  ready,
  coreUnreadable,
  installedCopyDiffers,
  unreachable,
  refused,
  coreUnknown,
  otherVersion,
  otherProgram,
}

enum GuardAction {
  engage('engage'),
  hold('hold'),
  lan('lan'),
  pause('pause'),
  allowDirect('allow-direct'),
  strict('strict'),
  repair('repair');

  const GuardAction(this.path);

  final String path;
}

/// The core was not started, as far as anybody knows.
final class CoreStartFailure implements Exception {
  const CoreStartFailure(
    this.cause, {
    required this.mayStartWithoutHelper,
    required this.needsAdmin,
  });

  /// A [HelperCheck], a [HelperRefusal] or a [NativeFailure].
  final Object cause;

  /// It is certain that no core runs and that one would reach the network.
  final bool mayStartWithoutHelper;

  /// The network guard is still up, so only the Helper can start a core that gets
  /// through, and an administrator has to agree to that first.
  final bool needsAdmin;

  @override
  String toString() => 'the core was not started: $cause';
}

/// What the app asks of the Helper, and what its answers mean.
final class HelperClient {
  HelperClient(
    this._line,
    this._site, {
    required void Function(String line) log,
    HelperFiles? files,
  }) : _log = log,
       _files = files ?? HelperFiles();

  static const _soon = Duration(seconds: 2);
  static const _start = Duration(seconds: 15);
  static const _stop = Duration(seconds: 6);
  static const _guard = Duration(seconds: 30);
  static const _update = Duration(seconds: 90);

  final HelperLine _line;
  final HelperSite _site;
  final HelperFiles _files;
  final void Function(String line) _log;

  /// [quiet] is for asking again and again. Hanging up on [until] ends it at once.
  Future<HelperCheck> check({bool quiet = false, Future<void>? until}) async {
    final (result, why) = await _check(until);
    if (!quiet && result != HelperCheck.ready) {
      _log(
        'the Helper is not ready: ${result.name}${why == null ? '' : ', $why'}',
      );
    }
    return result;
  }

  Future<(HelperCheck, Object?)> _check(Future<void>? until) async {
    final String hash;
    try {
      hash = await _files.coreHash(_site.core);
    } on Exception catch (error) {
      return (HelperCheck.coreUnreadable, error);
    }
    final bundled = _site.bundled;
    if (bundled != null) {
      try {
        if (!await _files.isSame(_site.helper, bundled)) {
          return (HelperCheck.installedCopyDiffers, null);
        }
      } on Exception catch (error) {
        return (HelperCheck.installedCopyDiffers, error);
      }
    }
    final call = _line.send('GET', '/ping?coreSha256=$hash', within: _soon);
    until?.then((_) => call.cancel()).ignore();
    final HelperReply reply;
    try {
      reply = await call.reply;
    } on NativeFailure catch (failure) {
      return (HelperCheck.unreachable, failure);
    }
    if (reply.protocol != _site.protocol) {
      return (HelperCheck.otherVersion, 'it speaks ${reply.protocol}');
    }
    if (reply.status != 200) {
      final refusal = HelperRefusal.of(reply);
      return refusal.code == 'coreSha256Mismatch'
          ? (HelperCheck.coreUnknown, null)
          : (HelperCheck.refused, refusal);
    }
    return _site.isHelper(reply.body)
        ? (HelperCheck.ready, null)
        : (HelperCheck.otherProgram, reply.body.trim());
  }

  /// The process of the core. Throws a [CoreStartFailure] otherwise. Nothing is asked
  /// of a Helper that is not ready: an older one might understand it differently.
  Future<int> start({
    required String address,
    required String secret,
    required bool isGuardUp,
  }) async {
    final check = await this.check();
    if (check != HelperCheck.ready) {
      throw _notStarted(check, isCertain: true, isGuardUp: isGuardUp);
    }
    try {
      return readStarted(
        await _ask('POST', '/start', _start, {
          'address': address,
          'sessionId': secret,
        }),
        secret,
      );
    } on Exception catch (error) {
      final cause = error is HelperRefusal ? error.without(secret) : error;
      _log('the Helper did not start the core: $cause');
      await _cleanUpAfter(secret);
      throw _notStarted(
        cause,
        isCertain: cause is HelperRefusal && cause.hasStartedNothing,
        isGuardUp: isGuardUp,
      );
    }
  }

  CoreStartFailure _notStarted(
    Object cause, {
    required bool isCertain,
    required bool isGuardUp,
  }) => CoreStartFailure(
    cause,
    mayStartWithoutHelper: isCertain && !isGuardUp,
    needsAdmin: isCertain && isGuardUp,
  );

  /// Or a core that came up after all would be left to itself.
  Future<void> _cleanUpAfter(String secret) async {
    try {
      await _askToStop(secret);
    } on Exception catch (error) {
      _log('nor did it stop one: $error');
    }
  }

  /// Comes back when that core is certain not to run, and throws when it may still.
  /// [pid] is the process it had.
  Future<void> stop(String secret, {int? pid}) async {
    try {
      await _askToStop(secret);
    } on NativeFailure catch (failure) {
      // What the Helper started goes when the Helper does.
      final isGone =
          failure.code != garbledAnswer.code &&
          pid != null &&
          !await _line.isRunning(pid);
      if (!isGone) {
        rethrow;
      }
      _log('the Helper is gone, and the core with it: $failure');
    }
  }

  Future<void> _askToStop(String secret) async {
    try {
      readStopped(
        await _ask('POST', '/stop', _stop, {'sessionId': secret}),
        secret,
      );
    } on HelperRefusal catch (refusal) {
      throw refusal.without(secret);
    }
  }

  Future<Json> guardStatus() async =>
      readAnswer(await _ask('GET', '/guard/status', _guard));

  Future<Json> guard(GuardAction action, [Json? body]) async =>
      readAnswer(await _ask('POST', '/guard/${action.path}', _guard, body));

  /// A name for the TUN of the next run that nothing on this computer has.
  Future<String> freeTunName() => _learn('/guard/tun', 'name');

  /// Tells the TUN of Windows from any other, so it goes into no log.
  Future<String> ownAdapterId() => _learn('/guard/adapter', 'id');

  Future<String> _learn(String path, String what) async =>
      switch (readAnswer(await _ask('GET', path, _guard))[what]) {
        final String text when text.isNotEmpty => text,
        _ => throw garbledAnswer,
      };

  Future<Json> updateStatus() async =>
      readAnswer(await _ask('GET', '/update', _soon));

  Future<Json> update(Json body) async =>
      readAnswer(await _ask('POST', '/update', _update, body));

  Future<String> logs() async {
    final reply = await _ask('GET', '/logs', _soon);
    return reply.status == 200 ? reply.body : throw HelperRefusal.of(reply);
  }

  Future<HelperReply> _ask(
    String method,
    String path,
    Duration within, [
    Json? body,
  ]) => _line
      .send(
        method,
        path,
        json: body == null ? null : json.encode(body),
        within: within,
      )
      .reply;
}
