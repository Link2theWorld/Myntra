import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

abstract class HelperRig {
  HelperLine get helper;
  void answer(String request, HelperReply reply);
  void holdAnswers();
}

void helperContract(HelperRig Function() make) {
  late HelperRig rig;

  setUp(() => rig = make());

  const within = Duration(seconds: 2);

  test('an answer comes back whole, refusals too', () async {
    rig.answer('GET /ping', (status: 200, protocol: '5', body: 'pong'));
    rig.answer('POST /start', (status: 409, protocol: null, body: '{}'));
    expect(await rig.helper.send('GET', '/ping', within: within).reply, (
      status: 200,
      protocol: '5',
      body: 'pong',
    ));
    final refused = rig.helper.send(
      'POST',
      '/start',
      json: '{"sessionId":"1"}',
      within: within,
    );
    expect((await refused.reply).status, 409);
  });

  test('no Helper is a failure', () async {
    await expectLater(
      rig.helper.send('GET', '/nothing', within: within).reply,
      failsWith('helper.not-there'),
    );
  });

  test('a cancelled call ends at once', () async {
    rig
      ..answer('GET /ping', (status: 200, protocol: null, body: ''))
      ..holdAnswers();
    final call = rig.helper.send('GET', '/ping', within: within);
    call.cancel();
    await expectLater(call.reply, failsWith('helper.cancelled'));
  });

  test('cancelling what is over changes nothing', () async {
    rig.answer('GET /ping', (status: 200, protocol: null, body: ''));
    final call = rig.helper.send('GET', '/ping', within: within);
    await call.reply;
    call.cancel();
    expect((await call.reply).status, 200);
    expect(
      (await rig.helper.send('GET', '/ping', within: within).reply).status,
      200,
    );
  });
}
