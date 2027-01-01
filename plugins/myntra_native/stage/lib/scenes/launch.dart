import '../scene.dart';

final class LaunchScene extends Scene {
  LaunchScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'readAutostart': (_) async => (await native.launch.readAutostart()).name,
    'startedAtLogin': (_) => native.launch.startedAtLogin,
  };
}
