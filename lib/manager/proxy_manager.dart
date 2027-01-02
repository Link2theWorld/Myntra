import 'dart:async';

import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProxyManager extends ConsumerStatefulWidget {
  final Widget child;

  const ProxyManager({super.key, required this.child});

  /// How long a browser can go out directly once the proxy is taken away.
  static const recheckPace = Duration(seconds: 3);

  @override
  ConsumerState createState() => _ProxyManagerState();
}

class _ProxyManagerState extends ConsumerState<ProxyManager> {
  Timer? _recheck;

  @override
  void initState() {
    super.initState();
    ref.listenManual(proxyStateProvider, (prev, next) {
      if (prev != next) {
        unawaited(_apply(next));
      }
    }, fireImmediately: true);
  }

  Future<void> _apply(ProxyState state) async {
    _recheck?.cancel();
    if (ref.read(systemProxyQueueProvider) == null) return;
    final failed = ref.read(systemProxyFailedProvider.notifier);
    await failed.apply(state);
    if (!mounted || state != ref.read(proxyStateProvider)) return;
    if (!state.systemProxy || !state.isStart && !state.held) return;
    _recheck?.cancel();
    _recheck = Timer.periodic(
      ProxyManager.recheckPace,
      (_) => unawaited(failed.recheck()),
    );
  }

  @override
  void dispose() {
    _recheck?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
