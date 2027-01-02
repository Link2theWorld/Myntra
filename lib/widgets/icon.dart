import 'package:fl_clash/providers/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:fl_clash/plugins/app_icon.dart'
    show appIconBodies, appIconIdOf, hostAppIconBody;

class PackageIcon extends ConsumerStatefulWidget {
  final String packageName;
  final double size;

  const PackageIcon({super.key, required this.packageName, required this.size});

  @override
  ConsumerState<PackageIcon> createState() => _PackageIconState();
}

class _PackageIconState extends ConsumerState<PackageIcon>
    with _PackageIconLoader<PackageIcon> {
  @override
  String packageNameOf(PackageIcon widget) => widget.packageName;

  @override
  (ImageProvider?, Future<ImageProvider?>?) lookUp(String packageName) {
    final source = ref.read(packageIconSourceProvider);
    return (
      source?.getCachedPackageIcon(packageName),
      source?.getPackageIcon(packageName),
    );
  }

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (icon == null) {
      return SizedBox(width: widget.size, height: widget.size);
    }
    return packageIconImage(icon, widget.size);
  }
}

/// Shows a package's cached icon at once and the one [lookUp] loads once it
/// lands, unless the widget has moved to another package by then.
mixin _PackageIconLoader<T extends StatefulWidget> on State<T> {
  ImageProvider? icon;
  var _generation = 0;

  String packageNameOf(T widget);

  (ImageProvider?, Future<ImageProvider?>?) lookUp(String packageName);

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (packageNameOf(oldWidget) != packageNameOf(widget)) {
      _resolve();
    }
  }

  void _resolve() {
    final generation = ++_generation;
    final (cached, load) = lookUp(packageNameOf(widget));
    icon = cached;
    load?.then((loaded) {
      if (mounted && generation == _generation) {
        onLoaded(loaded);
      }
    });
  }

  void onLoaded(ImageProvider? loaded) {
    if (loaded != null && loaded != icon) {
      setState(() {
        icon = loaded;
      });
    }
  }
}

Widget packageIconImage(ImageProvider icon, double size) =>
    Image(image: icon, gaplessPlayback: true, width: size, height: size);

/// Shows the icon of [packageName], an id from `appIconIdOf`. Null only where
/// the app is unknown or known to have no icon; else holds the icon room.
class OwnPackageIcon extends ConsumerStatefulWidget {
  final String packageName;
  final double size;
  final Widget Function(BuildContext context, Widget? icon) builder;

  const OwnPackageIcon({
    super.key,
    required this.packageName,
    required this.size,
    required this.builder,
  });

  @override
  ConsumerState<OwnPackageIcon> createState() => _OwnPackageIconState();
}

class _OwnPackageIconState extends ConsumerState<OwnPackageIcon>
    with _PackageIconLoader<OwnPackageIcon> {
  var _holdsRoom = false;

  @override
  String packageNameOf(OwnPackageIcon widget) => widget.packageName;

  @override
  (ImageProvider?, Future<ImageProvider?>?) lookUp(String packageName) {
    final source = packageName.isEmpty
        ? null
        : ref.read(packageIconSourceProvider);
    final cached = source?.getCachedOwnPackageIcon(packageName);
    final load = cached == null ? source?.getOwnPackageIcon(packageName) : null;
    _holdsRoom = load != null;
    return (cached?.icon, load);
  }

  @override
  void onLoaded(ImageProvider? loaded) {
    if (loaded != null) {
      super.onLoaded(loaded);
      return;
    }
    setState(() => _holdsRoom = false);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final icon = this.icon;
    return widget.builder(
      context,
      icon != null
          ? packageIconImage(icon, size)
          : _holdsRoom
          ? SizedBox.square(dimension: size)
          : null,
    );
  }
}
