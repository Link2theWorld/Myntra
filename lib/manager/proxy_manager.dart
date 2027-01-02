import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProxyManager extends ConsumerStatefulWidget {
  final Widget child;

  const ProxyManager({super.key, required this.child});

  @override
  ConsumerState createState() => _ProxyManagerState();
}

class _ProxyManagerState extends ConsumerState<ProxyManager> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(proxyStateProvider, (prev, next) {
      if (prev != next) {
        _apply(next);
      }
    }, fireImmediately: true);
  }

  Future<void> _apply(ProxyState state) async {
    final queue = ref.read(systemProxyQueueProvider);
    if (queue == null) return;
    final taken = await queue.apply(state);
    if (mounted) {
      ref.read(systemProxyFailedProvider.notifier).value = taken == false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
