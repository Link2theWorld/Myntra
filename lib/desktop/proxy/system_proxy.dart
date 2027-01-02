import 'dart:async';

import 'package:fl_clash/desktop/proxy/trouble.dart';
import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

enum LinkState {
  off,
  paused,

  /// On the way, for the first time or once more.
  starting,
  up,

  /// The Core is gone, and nobody tries any more.
  broken,
}

/// All that the system proxy depends on.
@immutable
final class ProxyWish {
  final bool isOn;
  final LinkState link;
  final int port;
  final List<String> bypass;

  /// The user wants the local port to be open whatever the system proxy does.
  final bool isPortOpen;

  const ProxyWish({
    required this.isOn,
    required this.link,
    required this.port,
    required this.bypass,
    this.isPortOpen = false,
  });

  @override
  bool operator ==(Object other) =>
      other is ProxyWish &&
      other.isOn == isOn &&
      other.link == link &&
      other.port == port &&
      listEquals(other.bypass, bypass) &&
      other.isPortOpen == isPortOpen;

  @override
  int get hashCode =>
      Object.hash(isOn, link, port, Object.hashAll(bypass), isPortOpen);
}

/// The port of the Core that programs on this computer connect to. Each call completes
/// once it is so.
abstract interface class LocalPort {
  Future<void> open(int port);

  Future<void> close(int port);
}

enum ProxyState {
  off,
  on,

  /// The settings of the system lead to a Core that is not there, so that no program
  /// gets out directly. The user can connect again or disconnect.
  blocking,
}

typedef ProxyStatus = ({
  ProxyState state,

  /// Myntra was cut off while it was connected, and has to connect again.
  bool isResuming,

  /// Somebody else has changed the settings of the system since.
  bool isChangedByOthers,

  /// Left without the proxy, and why.
  List<ProxySkip> skipped,
  List<String> droppedBypass,
  ProxyTrouble? trouble,
});

/// Keeps the proxy settings of the system in step with what the user wants.
///
/// One thing happens at a time, and only the last wish counts. The port is open before
/// the system is led to it, and closed after the system is led away. A connection that
/// broke off changes nothing: the system leads to nowhere until the user decides.
final class SystemProxy extends ValueNotifier<ProxyStatus> {
  static const _nothing = (
    state: ProxyState.off,
    isResuming: false,
    isChangedByOthers: false,
    skipped: <ProxySkip>[],
    droppedBypass: <String>[],
    trouble: null,
  );

  final ProxyControl _control;
  final LocalPort _ports;
  late final StreamSubscription<ProxyNotice> _notices;

  ProxyWish? _wish;
  Future<void>? _work;
  bool _isLeaving = false;

  /// Myntra was cut off while it was connected, and nobody has connected again or
  /// disconnected since.
  bool _isUndecided = false;

  /// Of the Core that is running now, which [_core] counts.
  final _open = <int>{};
  int _core = 0;

  /// What was written last, as far as it is known for certain.
  ({int port, List<String> bypass})? _held;
  bool _mayBeOurs = false;

  SystemProxy({required ProxyControl control, required LocalPort ports})
    : _control = control,
      _ports = ports,
      super(_nothing) {
    _notices = _control.notices.listen((notice) {
      if (notice == .changedByOthers) {
        _tell(isChangedByOthers: true, trouble: value.trouble);
      }
    });
  }

  /// The settings have to say that the local port is in use, and cannot close it.
  bool get needsPort => value.state != .off;

  /// Completes once the last wish has come true, or cannot.
  Future<void> get settled async {
    while (_work != null) {
      await _work;
    }
  }

  /// Before anything is shown. Completes with whether Myntra has to connect at once,
  /// because it was cut off while it was connected. When that cannot be found out, the
  /// system counts as [ProxyState.blocking], and the user decides.
  ///
  /// Until somebody connects, a link that is off puts nothing back: see [disconnect].
  Future<bool> start({required int mixedPort}) async {
    NativeFailure? failure;
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        await _control.clearLeftovers(mixedPort: mixedPort);
        if (await _control.inspect() == .notHeld) {
          return false;
        }
        failure = null;
        break;
      } on NativeFailure catch (error) {
        failure = error;
      }
    }
    _mayBeOurs = true;
    _isUndecided = true;
    _tell(
      state: .blocking,
      isResuming: failure == null,
      trouble: failure == null ? null : troubleOf(failure),
    );
    return failure == null;
  }

  /// For the user who disconnects while the system is blocked and there is no
  /// connection to end, as after [start].
  Future<void> disconnect() async {
    _isUndecided = false;
    await settled;
    if (_wish == null) {
      _work ??= _letGo().whenComplete(() => _work = null);
    } else {
      _catchUp();
    }
    await settled;
  }

  void update(ProxyWish wish) {
    if (wish == _wish) {
      return;
    }
    _wish = wish;
    _isUndecided &= wish.link == .off;
    if (wish.link != .up && wish.link != .paused) {
      // The Core that had them open is gone, or about to go.
      _open.clear();
      _core += 1;
    }
    _catchUp();
  }

  /// Once more from the beginning, after a failure or after somebody else has changed
  /// the settings.
  void retry() {
    _mayBeOurs |= _held != null;
    _held = null;
    _catchUp();
  }

  /// Nothing is switched on any more. With [forUpdate] the system keeps leading to
  /// Myntra, and the next version takes it up.
  ///
  /// Myntra may end as soon as this completes, and not before.
  Future<void> leave({bool forUpdate = false}) async {
    _isLeaving = true;
    if (!forUpdate) {
      await _letGo();
      return;
    }
    await settled;
    try {
      // By the time this is answered it is written down that Myntra leaves on purpose.
      await _control.inspect();
    } on NativeFailure catch (failure) {
      _tell(trouble: troubleOf(failure));
    }
  }

  void stay() {
    _isLeaving = false;
    _catchUp();
  }

  @override
  void dispose() {
    unawaited(_notices.cancel());
    super.dispose();
  }

  void _catchUp() {
    if (!_isLeaving && _wish != null) {
      _work ??= _follow().whenComplete(() => _work = null);
    }
  }

  Future<void> _follow() async {
    (ProxyWish, int)? done;
    while (!_isLeaving && (_wish!, _core) != done) {
      final wish = _wish!;
      done = (wish, _core);
      await _approach(wish);
    }
  }

  Future<void> _approach(ProxyWish wish) async {
    final isWanted = wish.isOn && wish.link != .off && wish.link != .paused;
    try {
      if (wish.isOn && _isUndecided) {
        _tell(state: .blocking, trouble: value.trouble);
      } else if (!isWanted) {
        await _letGo();
      } else if (wish.link == .up) {
        await _takeOver(wish);
      } else {
        final isOurs = _mayBeOurs || _held != null;
        _tell(state: isOurs ? .blocking : .off);
      }
      if (wish.link == .up && wish.isPortOpen) {
        await _openPort(wish.port);
      }
      if (_held != null || !_mayBeOurs) {
        await _closePortsBut({?_held?.port, if (wish.isPortOpen) wish.port});
      }
    } on NativeFailure catch (failure) {
      _tell(trouble: troubleOf(failure));
    }
  }

  Future<void> _takeOver(ProxyWish wish) async {
    await _openPort(wish.port);
    final held = _held;
    if (held != null &&
        held.port == wish.port &&
        listEquals(held.bypass, wish.bypass)) {
      _tell(state: .on);
      return;
    }
    // Whoever wants it gone while it is being written has to put it back. Should it
    // fail, some of it may lead to either port.
    _mayBeOurs = true;
    _held = null;
    final report = await _control.takeOver(
      port: wish.port,
      bypass: wish.bypass,
    );
    if (report.outcome == .nothingToDo) {
      return;
    }
    _held = (port: wish.port, bypass: wish.bypass);
    value = (
      state: .on,
      isResuming: false,
      isChangedByOthers: false,
      skipped: report.skipped,
      droppedBypass: report.droppedBypass,
      trouble: null,
    );
  }

  Future<void> _letGo() async {
    if (_mayBeOurs || _held != null) {
      try {
        await _control.restore();
      } on NativeFailure catch (failure) {
        _mayBeOurs = true;
        _tell(trouble: troubleOf(failure));
        return;
      }
    }
    _held = null;
    _mayBeOurs = false;
    value = _nothing;
  }

  Future<void> _openPort(int port) async {
    if (_open.contains(port)) {
      return;
    }
    final core = _core;
    try {
      await _ports.open(port);
    } on Object catch (error) {
      throw NativeFailure(.notReady, 'proxy.port-closed', detail: '$error');
    }
    if (core == _core) {
      _open.add(port);
    }
  }

  Future<void> _closePortsBut(Set<int> needed) async {
    for (final port in _open.difference(needed)) {
      _open.remove(port);
      await _ports.close(port);
    }
  }

  /// Without a [trouble] the last one is over.
  void _tell({
    ProxyState? state,
    bool? isResuming,
    bool? isChangedByOthers,
    ProxyTrouble? trouble,
  }) => value = (
    state: state ?? value.state,
    isResuming: isResuming ?? value.isResuming,
    isChangedByOthers: isChangedByOthers ?? value.isChangedByOthers,
    skipped: value.skipped,
    droppedBypass: value.droppedBypass,
    trouble: trouble,
  );
}
