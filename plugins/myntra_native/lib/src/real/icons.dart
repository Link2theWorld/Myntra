import '../api/icons.dart';
import '../bridge/api/icons.dart' as wire;
import 'wire.dart';

final class RealIcons implements AppIcons {
  @override
  Future<AppIcon> find(String program, {int? pid, required int pixels}) async {
    final icon = await ask(
      () => wire.appIcon(program: program, pid: pid, pixels: pixels),
    );
    return (kind: AppIconKind.values.byName(icon.kind.name), file: icon.file);
  }
}
