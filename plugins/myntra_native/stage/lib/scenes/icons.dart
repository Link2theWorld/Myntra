import '../scene.dart';

final class IconsScene extends Scene {
  IconsScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'find': (order) async {
      final icon = await native.icons.find(
        order['program'] as String,
        pixels: 64,
      );
      return {'kind': icon.kind.name, 'file': icon.file};
    },
  };
}
