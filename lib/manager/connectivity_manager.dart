import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/widgets.dart';
import 'package:rust_api/rust_api.dart' show NetworkState, networkChanges;

class ConnectivityManager extends StatefulWidget {
  final void Function(NetworkState state) onConnectivityChanged;
  final Stream<NetworkState>? connectivityStream;
  final Widget child;

  const ConnectivityManager({
    super.key,
    required this.onConnectivityChanged,
    this.connectivityStream,
    required this.child,
  });

  @override
  State<ConnectivityManager> createState() => _ConnectivityManagerState();
}

class _ConnectivityManagerState extends State<ConnectivityManager> {
  late final StreamSubscription<NetworkState> _subscription;

  @override
  void initState() {
    super.initState();
    final changes =
        widget.connectivityStream ??
        (system.isAndroid ? app!.networkChanges : networkChanges());
    _subscription = changes.listen(
      (state) => widget.onConnectivityChanged(state),
    );
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
