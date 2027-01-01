import '../scene.dart';

final class ProxyScene extends Scene {
  ProxyScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'inspect': (_) async => (await native.systemProxy.inspect()).name,
  };
}
