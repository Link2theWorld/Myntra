import 'dart:async';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

const _title = 'Myntra Stage';
const _bar = 40.0;

/// As the app does it: with the first picture, and after three ways there and back.
Future<void> showStageWindow(AppWindow window) async {
  MyntraBinding.ensureInitialized().follow(window.snapshots);
  await window.open(title: _title, look: _look(dark: false));
  window.setTitleBar(const TitleBarShape(height: _bar));
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  await window.show();
}

WindowLook _look({required bool dark}) =>
    (background: Color(dark ? 0xFF101418 : 0xFFF2F5F8), dark: dark);

final class WindowScene extends Scene {
  WindowScene(super.native, super.report);

  final _pretended = StreamController<WindowSnapshot>.broadcast();
  final _heard = <StreamSubscription<void>>[];
  Duration _answersAfter = Duration.zero;
  bool? _leaves;
  int _frames = 0;
  bool _isCounting = false;

  AppWindow get _window => native.window;

  @override
  Map<String, Act> get acts => {
    'open': (order) async {
      MyntraBinding.ensureInitialized().follow(_window.snapshots);
      final opened = await _window.open(
        title: _title,
        look: _look(dark: order['dark'] == true),
        placement: _placementOf(order),
      );
      _window.setTitleBar(const TitleBarShape(height: _bar));
      return _jsonOf(opened);
    },
    'openFailurePage': (_) async {
      await _window.openFailurePage(title: _title);
      return null;
    },
    // On its way out it hides even where no tray would bring it back.
    'leaving': (order) => _window.setLeaving(
      order['leaving'] == true,
      forUpdate: order['forUpdate'] == true,
    ),
    'show': (_) => _window.show(),
    'hide': (_) => _window.hide(),
    'toggle': (_) => _window.toggle(),
    'minimize': (_) => _window.minimize(),
    'toggleMaximized': (_) => _window.toggleMaximized(),
    'leaveFullScreen': (_) => _window.leaveFullScreen(),
    'pin': (order) => _window.setPinned(order['pinned'] == true),
    'look': (order) => _window.setLook(_look(dark: order['dark'] == true)),
    'titleBar': (order) => _window.setTitleBar(
      TitleBarShape(
        height: _number(order['height']) ?? _bar,
        holes: [
          for (final hole in order['holes'] as List<Object?>? ?? const [])
            _rectOf(hole!),
        ],
        maximizeButton: switch (order['maximizeButton']) {
          final Object button => _rectOf(button),
          null => null,
        },
      ),
    ),
    'snapshot': (_) => _jsonOf(_window.snapshot),
    'placement': (_) async => _jsonOfPlacement(await _window.placementNow()),
    'displays': (_) async => [
      for (final display in await _window.displays())
        {
          'area': _jsonOfRect(display.area),
          'workArea': _jsonOfRect(display.workArea),
          'scale': display.scale,
          'primary': display.primary,
        },
    ],
    'listen': (order) => _listen(order),
    'wantFocus': (_) => _wantFocus(),
    'frames': (_) => _countFrames(),
    'pretend': (order) => _pretend(order),
  };

  /// What the user and the system do, as it comes. A request to quit gets its answer
  /// `after` so many milliseconds, or none at all without `leave`.
  void _listen(Json order) {
    _leaves = order['leave'] as bool?;
    _answersAfter = Duration(milliseconds: order['after'] as int? ?? 0);
    if (_heard.isNotEmpty) {
      return;
    }
    _heard.addAll([
      _window.snapshots.listen((now) => report('window.state', _jsonOf(now))),
      _window.placements.listen(
        (placement) => report('window.placement', _jsonOfPlacement(placement)),
      ),
      _window.closeRequests.listen((_) => report('window.closeAsked')),
      _window.quitRequests.listen((request) async {
        report('window.quitAsked', {'reason': request.reason.name});
        await Future<void>.delayed(_answersAfter);
        if (_leaves case final leave?) {
          report('window.answered');
          request.answer(leave: leave);
        }
      }),
    ]);
  }

  /// As a text field does when it comes up.
  void _wantFocus() {
    final dispatcher = PlatformDispatcher.instance;
    dispatcher.requestViewFocusChange(
      viewId: dispatcher.implicitView!.viewId,
      state: ViewFocusState.focused,
      direction: ViewFocusDirection.undefined,
    );
  }

  /// How many were drawn since the last time, and what the interface believes.
  Json _countFrames() {
    final binding = SchedulerBinding.instance;
    if (!_isCounting) {
      _isCounting = true;
      binding.addPersistentFrameCallback((_) => _frames++);
    }
    final frames = _frames;
    _frames = 0;
    return {
      'drawn': frames,
      'state': binding.lifecycleState?.name,
      'enabled': binding.framesEnabled,
    };
  }

  /// Lets the frames follow a window that is only said to be there.
  Object? _pretend(Json order) {
    MyntraBinding.ensureInitialized().follow(_pretended.stream);
    _pretended.add(
      WindowSnapshot(
        visible: order['visible'] as bool? ?? true,
        minimized: order['minimized'] as bool? ?? false,
        screenDark: order['screenDark'] as bool? ?? false,
      ),
    );
    return null;
  }
}

double? _number(Object? value) => (value as num?)?.toDouble();

SavedPlacement? _placementOf(Json order) {
  final width = _number(order['width']);
  final height = _number(order['height']);
  if (width == null || height == null) {
    return null;
  }
  final left = _number(order['left']);
  final top = _number(order['top']);
  return SavedPlacement(
    size: Size(width, height),
    topLeft: left != null && top != null ? Offset(left, top) : null,
    scale: _number(order['scale']),
    maximized: order['maximized'] == true,
  );
}

Json _jsonOfPlacement(SavedPlacement? placement) => {
  'width': placement?.size.width,
  'height': placement?.size.height,
  'left': placement?.topLeft?.dx,
  'top': placement?.topLeft?.dy,
  'scale': placement?.scale,
  'maximized': placement?.maximized,
};

Json _jsonOf(WindowSnapshot now) => {
  'visible': now.visible,
  'focused': now.focused,
  'minimized': now.minimized,
  'maximized': now.maximized,
  'fullScreen': now.fullScreen,
  'pinned': now.pinned,
  'screenDark': now.screenDark,
  'bounds': _jsonOfRect(now.bounds),
  'scale': now.scale,
  'canPosition': now.canPosition,
  'canPin': now.canPin,
};

List<double> _jsonOfRect(Rect rect) => [
  rect.left,
  rect.top,
  rect.width,
  rect.height,
];

Rect _rectOf(Object list) {
  final [left, top, width, height] = [
    for (final length in list as List<Object?>) _number(length)!,
  ];
  return Rect.fromLTWH(left, top, width, height);
}
