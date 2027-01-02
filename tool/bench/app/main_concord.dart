import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui'
    show FramePhase, FrameTiming, PointerDeviceKind, channelBuffers;

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/main.dart' show runApplication;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

/// The desktop app as it ships, with a hand inside that tool/bench moves over a
/// loopback socket: it finds text on the screen, taps, scrolls and counts
/// frames. It knows nothing of the app but how it starts, so an older or a
/// rewritten app takes it unchanged.
Future<void> main() async {
  final env = Platform.environment;
  if (env['MYNTRA_BENCH'] != '1' ||
      !kDebugMode &&
          (env['GITHUB_ACTIONS'] != 'true' ||
              env['RUNNER_ENVIRONMENT'] != 'github-hosted')) {
    stderr.writeln('The bench takes the machine over: a GitHub runner only.');
    exit(64);
  }
  final port = int.parse(env['MYNTRA_BENCH_PORT'] ?? '18999');
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
  server.listen((socket) => unawaited(_serve(socket)));
  final extension = Platform.isWindows ? '.exe' : '';
  final directory = p.dirname(Platform.resolvedExecutable);
  final core = ['mynthe', 'concord']
      .map((name) => p.join(directory, '$name$extension'))
      .firstWhere((path) => File(path).existsSync());
  await runApplication(
    concord: (
      core: () => CoreController.concord(core),
      root: Directory(env['MYNTRA_BENCH_HOME']!),
    ),
  );
}

Future<void> _serve(Socket socket) async {
  final lines = socket
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final line in lines) {
    Object? answer;
    try {
      answer = {'ok': await _do(json.decode(line) as Map<String, Object?>)};
    } catch (error) {
      answer = {'error': '$error'};
    }
    socket.writeln(json.encode(answer));
    await socket.flush();
  }
}

Future<Object?> _do(Map<String, Object?> ask) async {
  double number(String key, double other) =>
      (ask[key] as num?)?.toDouble() ?? other;
  switch (ask['do']) {
    case 'texts':
      return [
        for (final (text, rect) in _texts())
          [text, rect.left, rect.top, rect.width, rect.height],
      ];
    case 'clock':
      return Timeline.now;
    case 'names':
      return [for (final (name, _, _) in _names()) name];
    case 'tap':
      final rect = _find(
        ask['text'] as String?,
        name: ask['name'] as String?,
        nth: (ask['nth'] as int?) ?? 0,
        whole: ask['whole'] != false,
      );
      final button = ask['right'] == true
          ? kSecondaryMouseButton
          : kPrimaryButton;
      await _tap(
        rect.center + Offset(number('dx', 0), number('dy', 0)),
        button,
      );
      return [rect.center.dx, rect.center.dy];
    case 'tapAt':
      final button = ask['right'] == true
          ? kSecondaryMouseButton
          : kPrimaryButton;
      await _tap(Offset(number('x', 0), number('y', 0)), button);
      return null;
    case 'back':
      channelBuffers.push(
        SystemChannels.navigation.name,
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      return null;
    case 'size':
      final view = WidgetsBinding.instance.platformDispatcher.implicitView!;
      final size = view.physicalSize / view.devicePixelRatio;
      return [size.width, size.height, view.devicePixelRatio];
    case 'scroll':
      return _scroll(
        seconds: number('seconds', 5),
        toStart: ask['to'] == 'start',
      );
    case 'lists':
      return [
        for (final state in _scrollables())
          [
            state.position.maxScrollExtent,
            state.position.viewportDimension,
            state.position.pixels,
          ],
      ];
    case 'settle':
      return _settle(
        quiet: Duration(milliseconds: number('quiet', 300).round()),
        most: Duration(milliseconds: number('most', 5000).round()),
      );
    case 'frames':
      return _frames(ask['on'] == true);
    case 'rebuilds':
      return _rebuilds(ask['on'] == true);
  }
  throw ArgumentError.value(ask['do'], 'do');
}

RenderView get _view => RendererBinding.instance.renderViews.first;

Iterable<(String, Rect, RenderParagraph)> _paragraphs() sync* {
  final found = <RenderParagraph>[];
  void visit(RenderObject object) {
    if (object is RenderParagraph) found.add(object);
    if (object is RenderExcludeSemantics ||
        object is RenderSemanticsAnnotations) {
      object.visitChildren(visit);
    } else {
      object.visitChildrenForSemantics(visit);
    }
  }

  visit(_view);
  for (final object in found) {
    final rect = _place(object);
    if (rect == null) continue;
    yield (
      object.text.toPlainText(includeSemanticsLabels: false).trim(),
      rect,
      object,
    );
  }
}

/// Where [object] is on the screen, or null for one that is not.
Rect? _place(RenderBox object) {
  if (!object.attached || !object.hasSize || object.size.isEmpty) return null;
  final rect = MatrixUtils.transformRect(
    object.getTransformTo(null),
    Offset.zero & object.size,
  );
  return rect.overlaps(Offset.zero & _view.size) ? rect : null;
}

/// What a screen reader calls each thing, for buttons that show no words.
Iterable<(String, Rect, RenderBox)> _names() sync* {
  final found = <(String, RenderBox)>[];
  void visit(Element element) {
    if (element.widget case Semantics(
      properties: SemanticsProperties(:final label?),
    )) {
      final object = element.renderObject;
      if (object is RenderBox) found.add((label, object));
    }
    element.debugVisitOnstageChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.debugVisitOnstageChildren(visit);
  for (final (name, object) in found) {
    final rect = _place(object);
    if (rect != null) yield (name, rect, object);
  }
}

Iterable<(String, Rect)> _texts() => [
  for (final (text, rect, _) in _paragraphs())
    if (text.isNotEmpty) (text, rect),
];

/// Whether a press at [at] gets to [object] and not to a panel over it.
bool _isReached(RenderObject object, Offset at) {
  final result = HitTestResult();
  GestureBinding.instance.hitTestInView(result, at, _view.flutterView.viewId);
  return result.path.any((entry) => identical(entry.target, object));
}

Rect _find(
  String? text, {
  required String? name,
  required int nth,
  required bool whole,
}) {
  final wanted = (text ?? name)!;
  final matches = [
    for (final (found, rect, object) in text != null ? _paragraphs() : _names())
      if (whole ? found == wanted : found.contains(wanted)) (rect, object),
  ];
  final reached = [
    for (final (rect, object) in matches)
      if (_isReached(object, rect.center)) rect,
  ];
  final rects = reached.isEmpty
      ? [for (final (rect, _) in matches) rect]
      : reached;
  if (rects.length <= nth) throw StateError('No "$wanted" on the screen');
  return rects[nth];
}

var _pointer = 900;

Future<void> _tap(Offset at, int button) async {
  final gestures = GestureBinding.instance;
  final viewId = _view.flutterView.viewId;
  final pointer = ++_pointer;
  const kind = PointerDeviceKind.mouse;
  Duration now() => SchedulerBinding.instance.currentSystemFrameTimeStamp;
  gestures
    ..handlePointerEvent(
      PointerAddedEvent(
        viewId: viewId,
        timeStamp: now(),
        device: pointer,
        kind: kind,
        position: at,
      ),
    )
    ..handlePointerEvent(
      PointerHoverEvent(
        viewId: viewId,
        timeStamp: now(),
        device: pointer,
        kind: kind,
        position: at,
      ),
    );
  await Future<void>.delayed(const Duration(milliseconds: 50));
  gestures.handlePointerEvent(
    PointerDownEvent(
      viewId: viewId,
      timeStamp: now(),
      pointer: pointer,
      device: pointer,
      kind: kind,
      position: at,
      buttons: button,
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 60));
  gestures
    ..handlePointerEvent(
      PointerUpEvent(
        viewId: viewId,
        timeStamp: now(),
        pointer: pointer,
        device: pointer,
        kind: kind,
        position: at,
      ),
    )
    ..handlePointerEvent(
      PointerRemovedEvent(
        viewId: viewId,
        timeStamp: now(),
        device: pointer,
        kind: kind,
        position: at,
      ),
    );
}

List<ScrollableState> _scrollables() {
  final found = <ScrollableState>[];
  void visit(Element element) {
    if (element case StatefulElement(:final ScrollableState state)
        when state.position.hasContentDimensions &&
            state.position.axis == Axis.vertical &&
            state.position.maxScrollExtent > 0) {
      found.add(state);
    }
    element.debugVisitOnstageChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.debugVisitOnstageChildren(visit);
  return found..sort(
    (a, b) => b.position.maxScrollExtent.compareTo(a.position.maxScrollExtent),
  );
}

/// Turns the wheel once a frame over the longest list, as far each time as it
/// takes to reach its other end in [seconds], or its start.
Future<Object?> _scroll({
  required double seconds,
  required bool toStart,
}) async {
  final state = _scrollables().firstOrNull;
  if (state == null) throw StateError('No list to scroll');
  final box = state.context.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(box.size.center(Offset.zero));
  final scheduler = SchedulerBinding.instance;
  final clock = Stopwatch()..start();
  final back =
      toStart || state.position.pixels > state.position.maxScrollExtent / 2;
  final wheel = back == axisDirectionIsReversed(state.axisDirection) ? 1 : -1;
  var turns = 0;
  while (state.mounted) {
    final position = state.position;
    final left = back
        ? position.pixels - position.minScrollExtent
        : position.maxScrollExtent - position.pixels;
    if (left < 1 || clock.elapsed.inSeconds > seconds * 4) break;
    final time = seconds - clock.elapsedMicroseconds / 1e6;
    final step = time <= 1 / 60 ? left : left / (time * 60);
    GestureBinding.instance.handlePointerEvent(
      PointerScrollEvent(
        viewId: _view.flutterView.viewId,
        timeStamp: scheduler.currentSystemFrameTimeStamp,
        position: at,
        scrollDelta: Offset(0, step * wheel),
      ),
    );
    turns++;
    scheduler.scheduleFrame();
    await scheduler.endOfFrame;
  }
  return {
    'turns': turns,
    'ms': clock.elapsedMilliseconds,
    'pixels': state.mounted ? state.position.pixels : null,
    'most': state.mounted ? state.position.maxScrollExtent : null,
  };
}

Future<Object?> _settle({
  required Duration quiet,
  required Duration most,
}) async {
  final clock = Stopwatch()..start();
  var last = clock.elapsed;
  var counting = true;
  void frame(Duration _) {
    last = clock.elapsed;
    if (counting) WidgetsBinding.instance.addPostFrameCallback(frame);
  }

  WidgetsBinding.instance.addPostFrameCallback(frame);
  while (clock.elapsed < most && clock.elapsed - last < quiet) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  counting = false;
  return clock.elapsed - last >= quiet;
}

List<List<int>>? _taken;

void _take(List<FrameTiming> timings) {
  for (final timing in timings) {
    _taken?.add([
      timing.timestampInMicroseconds(FramePhase.vsyncStart),
      timing.vsyncOverhead.inMicroseconds,
      timing.buildDuration.inMicroseconds,
      timing.rasterDuration.inMicroseconds,
      timing.totalSpan.inMicroseconds,
    ]);
  }
}

Future<Object?> _frames(bool on) async {
  final scheduler = SchedulerBinding.instance;
  if (on) {
    // The engine hands the timings over in batches, up to a second late.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (_taken == null) scheduler.addTimingsCallback(_take);
    _taken = [];
    return null;
  }
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  scheduler.removeTimingsCallback(_take);
  final taken = _taken;
  _taken = null;
  return taken;
}

Map<String, int>? _built;

/// Counts what each frame builds again. Only a debug build is told.
Object? _rebuilds(bool on) {
  if (on) {
    _built = {};
    debugOnRebuildDirtyWidget = (element, _) {
      _built?.update(
        '${element.widget.runtimeType}',
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    };
    return null;
  }
  debugOnRebuildDirtyWidget = null;
  final built = _built;
  _built = null;
  return built;
}
