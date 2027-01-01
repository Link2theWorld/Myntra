import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class TrayScene extends Scene {
  TrayScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'present': (order) async {
      final outcome = await native.tray.present(
        TrayPicture(
          icon: order['icon'] as String,
          label: 'Myntra Stage',
          rows: const [TrayRow('quit', 'Quit')],
        ),
      );
      return outcome.name;
    },
    'dismiss': (_) => native.tray.dismiss(),
  };
}
