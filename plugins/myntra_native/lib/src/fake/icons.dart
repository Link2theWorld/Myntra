import '../api/icons.dart';
import 'part.dart';

final class FakeIcons extends FakePart implements AppIcons {
  /// By program. Without one it is [general], and any other has [fallback].
  final Map<String, AppIcon> icons = {};
  AppIcon general = (kind: AppIconKind.generic, file: '/general.png');
  AppIcon fallback = (kind: AppIconKind.none, file: null);

  @override
  Future<AppIcon> find(String program, {int? pid, required int pixels}) => act(
    'find $program${pid == null ? '' : ' of $pid'} at $pixels',
    () => icons[program] ?? (program.isEmpty ? general : fallback),
  );
}
