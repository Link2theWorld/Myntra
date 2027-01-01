import '../api/icons.dart';
import 'part.dart';

final class FakeIcons extends FakePart implements AppIcons {
  /// By program.
  final Map<String, AppIcon> icons = {};
  AppIcon fallback = (kind: AppIconKind.generic, file: null);

  @override
  Future<AppIcon> find(String program, {int? pid, required int pixels}) =>
      act('find $program', () => icons[program] ?? fallback);
}
