import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class HelperScene extends Scene {
  HelperScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'send': (order) async {
      final reply = await _call(order).reply;
      return {
        'status': reply.status,
        'protocol': reply.protocol,
        'body': reply.body,
      };
    },
    'changeMind': (order) async {
      final call = _call(order);
      Future<void>.delayed(const Duration(milliseconds: 100), call.cancel);
      return (await call.reply).status;
    },
  };

  HelperCall _call(Json order) => native.helper.send(
    order['method'] as String,
    order['path'] as String,
    json: order['json'] as String?,
    within: const Duration(seconds: 5),
  );
}
