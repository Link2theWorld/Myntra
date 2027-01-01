import '../scene.dart';

final class HelperScene extends Scene {
  HelperScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'send': (order) async {
      final reply = await native.helper
          .send(
            order['method'] as String,
            order['path'] as String,
            within: const Duration(seconds: 5),
          )
          .reply;
      return {'status': reply.status, 'body': reply.body};
    },
  };
}
