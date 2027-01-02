import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The two that only work while the window is in front, in safe mode too. They come
/// after everything else, so that Escape first closes what is open.
final class WindowKeys extends StatefulWidget {
  const WindowKeys({
    required this.onHide,
    required this.onBack,
    required this.child,
    super.key,
  });

  final VoidCallback onHide;
  final VoidCallback onBack;
  final Widget child;

  @override
  State<WindowKeys> createState() => _WindowKeysState();
}

final class _WindowKeysState extends State<WindowKeys> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_handle);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_handle);
    super.dispose();
  }

  KeyEventResult _handle(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final held = (
      keyboard.isControlPressed,
      keyboard.isMetaPressed,
      keyboard.isAltPressed || keyboard.isShiftPressed,
    );
    if (held == (!isMac, isMac, false) && _isW(event)) {
      widget.onHide();
      return KeyEventResult.handled;
    }
    if (held == (false, false, false) &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onBack();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// By the letter, and by the place where the layout has no Latin ones.
  static bool _isW(KeyEvent event) {
    final letter = event.logicalKey;
    return letter == LogicalKeyboardKey.keyW ||
        (letter.keyId > 0x7f && event.physicalKey == PhysicalKeyboardKey.keyW);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
