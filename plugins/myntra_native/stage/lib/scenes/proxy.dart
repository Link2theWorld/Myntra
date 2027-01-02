import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show runApp;
import 'package:myntra_native/myntra_native.dart';

import '../backdrop.dart';
import '../scene.dart';
import '../stage.dart';

/// The stage as a Myntra of its own, with a Core that dies along with it, which goes on
/// where the last one was cut off. Nobody holds the other end of its input when the
/// system opens it again, so it takes its orders at [_door].
Future<void> main() async {
  MyntraBinding.ensureInitialized();
  runApp(const Backdrop());
  final native = await startMyntraNative(edition: 'stage');
  final log = File('${native.identity.dataDir}/stage.log');
  native.log.listen(
    (line) => log.writeAsStringSync('$pid ${line.text}\n', mode: .append),
  );
  await ProxyScene.goOn(native);
  final door = await ServerSocket.bind(InternetAddress.loopbackIPv4, _door);
  await for (final line in door) {
    unawaited(_follow(line, native));
  }
}

const _door = 17811;
const _port = 17812;

Future<void> _follow(Socket line, MyntraNative native) async {
  final stage = Stage(native, line.writeln);
  final orders = line.cast<List<int>>().transform(utf8.decoder);
  await orders
      .transform(const LineSplitter())
      .forEach((order) => unawaited(stage.take(order)))
      .catchError((Object _) {});
  line.destroy();
}

final class ProxyScene extends Scene {
  ProxyScene(super.native, super.report);

  static final _core = _Core();
  static String _found = '';

  static const _list = [
    'localhost',
    '*.local',
    '10.*',
    '192.168.*',
    'fd00::1',
    'intra.example/',
  ];

  /// What Myntra does when it starts.
  static Future<void> goOn(MyntraNative native) async {
    final watch = Stopwatch()..start();
    await native.systemProxy.clearLeftovers(mixedPort: _port);
    final hold = await native.systemProxy.inspect();
    _found = '${hold.name} after ${watch.elapsedMilliseconds} ms';
    if (hold != .notHeld) {
      await _core.open(_port);
      await native.systemProxy.takeOver(port: _port, bypass: _list);
    }
  }

  @override
  Map<String, Act> get acts => {
    'inspect': (_) async => (await native.systemProxy.inspect()).name,
    'pid': (_) => pid,
    'found': (_) => _found,
    'connect': (order) async {
      final port = order['port'] as int? ?? _port;
      await _core.open(port);
      final report = await native.systemProxy.takeOver(
        port: port,
        bypass: _list,
      );
      return _told(report);
    },
    'restore': (_) async => _told(await native.systemProxy.restore()),
    'close': (_) => _core.close(),
    'served': (_) => _core.served,
    'hosts': (_) => _core.hosts.toList(),
    'age': (order) {
      final file = File('${native.identity.dataDir}/system-proxy.json');
      final record = jsonDecode(file.readAsStringSync()) as Json;
      final reopened = record['reopened'] as int?;
      if (reopened != null) {
        record['reopened'] = reopened - (order['seconds']! as int);
        file.writeAsStringSync(jsonEncode(record), flush: true);
      }
      return reopened;
    },
    'exit': (_) => exit(0),
  };

  String _told(ProxyReport report) =>
      [report.outcome.name, for (final skip in report.skipped) skip].join(' ');
}

/// Stands for the Core: a proxy that answers everything itself.
final class _Core {
  final _doors = <int, HttpServer>{};
  final hosts = <String>{};
  int served = 0;

  Future<void> open(int port) async {
    if (_doors.containsKey(port)) {
      return;
    }
    final door = _doors[port] = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      shared: true,
    );
    door.listen((request) {
      served += 1;
      hosts.add(request.uri.host);
      unawaited(request.response.close().then<void>((_) {}, onError: (_) {}));
    });
  }

  Future<void> close() async {
    final doors = [..._doors.values];
    _doors.clear();
    for (final door in doors) {
      await door.close(force: true);
    }
  }
}
