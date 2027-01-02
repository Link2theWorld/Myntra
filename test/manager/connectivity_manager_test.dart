import 'dart:async';

import 'package:fl_clash/manager/connectivity_manager.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/rust_api.dart' show NetworkState;

const _wifi = NetworkState(wifi: true, vpn: false);
const _cellular = NetworkState(wifi: false, vpn: false);

void main() {
  testWidgets('hands every change on, a repeated one too, until it is gone', (
    tester,
  ) async {
    final networks = StreamController<NetworkState>();
    addTearDown(networks.close);
    final seen = <NetworkState>[];
    await tester.pumpWidget(
      ConnectivityManager(
        connectivityStream: networks.stream,
        onConnectivityChanged: seen.add,
        child: const SizedBox.shrink(),
      ),
    );

    for (final state in [_wifi, _wifi, _cellular]) {
      networks.add(state);
      await tester.pump();
    }
    expect(seen, [_wifi, _wifi, _cellular]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(networks.hasListener, isFalse);
  });

  testWidgets('hands changes to the callback it has now', (tester) async {
    final networks = StreamController<NetworkState>();
    addTearDown(networks.close);
    final seen = <String>[];
    for (final name in ['first', 'second']) {
      await tester.pumpWidget(
        ConnectivityManager(
          connectivityStream: networks.stream,
          onConnectivityChanged: (_) => seen.add(name),
          child: const SizedBox.shrink(),
        ),
      );
      networks.add(_wifi);
      await tester.pump();
    }

    expect(seen, ['first', 'second']);
  });
}
