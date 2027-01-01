import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class DiagnosticsScene extends Scene {
  DiagnosticsScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'read': (_) async {
      final host = await readHostDiagnostics();
      return {'hosts': host.hostsOverrides.length};
    },
  };
}
