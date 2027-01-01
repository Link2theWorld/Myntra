import '../scene.dart';

final class ShortcutsScene extends Scene {
  ShortcutsScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'keyLabels': (_) async {
      final labels = await native.shortcuts.keyLabels();
      return {
        for (final MapEntry(:key, :value) in labels.entries) '$key': value,
      };
    },
  };
}
