enum AppIconKind { own, generic, none }

typedef AppIcon = ({AppIconKind kind, String? file});

abstract interface class AppIcons {
  /// Without a [program] it is the one for programs in general. An icon that could
  /// not be read throws: that is not the same as not having one.
  Future<AppIcon> find(String program, {int? pid, required int pixels});
}
