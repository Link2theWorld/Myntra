import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef _Problem = ({HotAction action, String text});

class ShortcutsView extends ConsumerStatefulWidget {
  const ShortcutsView({super.key});

  @override
  ConsumerState<ShortcutsView> createState() => _ShortcutsViewState();
}

class _ShortcutsViewState extends ConsumerState<ShortcutsView> {
  static const _rows = [
    (HotAction.view, AppGlyphs.eye),
    (HotAction.start, AppGlyphs.power),
  ];

  /// Shift alone would take a capital letter from every other app.
  static const _required = [
    KeyboardModifier.control,
    KeyboardModifier.alt,
    KeyboardModifier.meta,
  ];
  static const _accepted = [..._required, KeyboardModifier.shift];

  static final _labels = ShortcutLabels.host();

  late final _recording = ref.read(hotKeyRecordingProvider.notifier);
  late final _keys = FocusNode(
    debugLabel: 'shortcut',
    skipTraversal: true,
    onKeyEvent: _handleKey,
  )..addListener(_handleFocus);

  HotAction? _listening;
  Set<KeyboardModifier> _held = const {};
  _Problem? _problem;

  /// What an action had before the key whose registration is on its way.
  HotKeyAction? _former;

  @override
  void dispose() {
    if (_listening != null) {
      final recording = _recording;
      scheduleMicrotask(() => recording.value = false);
    }
    _keys.dispose();
    super.dispose();
  }

  void _listen(HotAction action) {
    setState(() {
      _listening = action;
      _held = const {};
      _problem = null;
    });
    _recording.value = true;
    _keys.requestFocus();
  }

  void _stop() {
    if (_listening == null) {
      return;
    }
    setState(() {
      _listening = null;
      _problem = null;
    });
    _recording.value = false;
    _keys.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
  }

  // Another window in front takes the focus too, and there the keys should work.
  void _handleFocus() {
    if (!_keys.hasPrimaryFocus) {
      _stop();
    }
  }

  void _put(HotKeyAction next) {
    ref
        .read(hotKeyActionsProvider.notifier)
        .update(
          (actions) => [
            for (final item in actions)
              if (item.action != next.action) item,
            if (next.key != null) next,
          ],
        );
  }

  void _clear(HotAction action) {
    setState(() => _problem = null);
    _put(HotKeyAction(action: action));
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    final action = _listening;
    if (action == null) {
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    final pressed = HardwareKeyboard.instance.physicalKeysPressed;
    final held = {
      for (final modifier in _accepted)
        if (modifier.physicalKeys.any(pressed.contains)) modifier,
    };
    final key = event.physicalKey;
    if (event is! KeyDownEvent || isModifierKey(key)) {
      setState(() => _held = held);
    } else if (held.isEmpty && key == PhysicalKeyboardKey.escape) {
      _stop();
    } else {
      _choose(
        HotKeyAction(action: action, key: key.usbHidUsage, modifiers: held),
      );
    }
    return KeyEventResult.handled;
  }

  void _choose(HotKeyAction next) {
    final l = context.appLocalizations;
    void refuse(String text) =>
        setState(() => _problem = (action: next.action, text: text));

    if (!next.modifiers.any(_required.contains)) {
      refuse(l.hotkeyNeedsModifier(_required.map(_labels.modifier).join(' ')));
      return;
    }
    final owner = ref
        .read(hotKeyActionsProvider)
        .firstWhereOrNull(
          (item) =>
              item.action != next.action &&
              item.key == next.key &&
              setEquals(
                item.modifiers.intersection(_accepted.toSet()),
                next.modifiers,
              ),
        );
    if (owner != null) {
      refuse(l.shortcutTaken(owner.action.label));
      return;
    }
    _former = ref.read(getHotKeyActionProvider(next.action));
    _put(next);
    _stop();
  }

  void _handleRegistered(Map<HotAction, String> failures) {
    final former = _former;
    _former = null;
    if (former == null || !failures.containsKey(former.action)) {
      return;
    }
    _put(former);
    setState(() {
      _problem = (
        action: former.action,
        text: context.appLocalizations.shortcutRefused,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    ref.listen(hotKeyFailuresProvider, (_, next) => _handleRegistered(next));
    return Scaffold(
      title: l.hotkeyManagement,
      body: Focus(
        focusNode: _keys,
        child: ListView(
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 16 + context.bottomInset,
          ),
          children: [
            generateSection(
              items: [
                for (final (action, glyph) in _rows) _buildRow(action, glyph),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(HotAction action, Glyph glyph) {
    final l = context.appLocalizations;
    final insets = context.listInsets;
    final bound = ref.watch(getHotKeyActionProvider(action));
    final key = bound.key;
    final listening = _listening == action;
    final works =
        isValidHotKey(bound.modifiers, key) &&
        !ref.watch(hotKeyFailuresProvider).containsKey(action);
    final problem = switch (_problem) {
      (action: final failed, :final text) when failed == action => text,
      _ when key != null && !listening && !works => l.shortcutRefused,
      _ => null,
    };
    final removable = listening || key != null;
    final keys = listening && _held.isNotEmpty
        ? _KeyCaps(_labels.modifierParts(_held))
        : !listening && key != null
        ? _KeyCaps(_labels.parts(bound.modifiers, key))
        : Text(
            listening ? l.shortcutPress : l.shortcutUnset,
            style: AppTextStyle.body
                .of(context)
                .copyWith(
                  color: listening
                      ? context.colorScheme.primary
                      : context.colorScheme.onSurfaceVariant,
                ),
          );
    Widget rowWith({Widget? beside, Widget? below}) => ListItem(
      leading: GlyphIcon(glyph),
      title: Text(action.label),
      subtitle: below == null && problem == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                ?below,
                if (problem != null)
                  Text(
                    problem,
                    style: TextStyle(color: context.colorScheme.error),
                  ),
              ],
            ),
      padding: EdgeInsetsDirectional.only(
        start: insets.leading,
        end:
            insets.trailing -
            (removable ? MinIconButtonTheme.edgeInsetOf(context) : 0),
      ),
      trailing: beside == null && !removable
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (beside != null) Flexible(child: beside),
                if (removable)
                  MinIconButtonTheme(
                    child: IconButton(
                      tooltip: listening ? l.cancel : l.remove,
                      icon: const GlyphIcon(AppGlyphs.close),
                      onPressed: listening ? _stop : () => _clear(action),
                    ),
                  ),
              ],
            ),
      onTap: listening ? _stop : () => _listen(action),
    );
    return TapRegion(
      enabled: listening,
      onTapOutside: (_) => _stop(),
      child: WidthBuilder(
        builder: (context, width) => isRoomyRow(context, width)
            ? rowWith(beside: keys)
            : rowWith(below: keys),
      ),
    );
  }
}

class _KeyCaps extends StatelessWidget {
  const _KeyCaps(this.parts);

  final List<String> parts;

  static const _minWidth = 26.0;

  @override
  Widget build(BuildContext context) {
    final style = AppTextStyle.subheadline
        .of(context)
        .copyWith(color: context.colorScheme.onSurface);
    return Semantics(
      label: parts.join(' '),
      excludeSemantics: true,
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final part in parts)
            Container(
              constraints: const BoxConstraints(minWidth: _minWidth),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: ShapeDecoration(
                shape: AppShape.sm,
                color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(part, style: style),
              ),
            ),
        ],
      ),
    );
  }
}
