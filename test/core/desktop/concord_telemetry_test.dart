import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/site_rule_plan.dart' show SiteGroupKind;
import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/policy_builder.dart'
    show concordBlockedGroup, concordSiteGroup;
import 'package:fl_clash/core/desktop/concord_core_handler.dart';
import 'package:fl_clash/core/desktop/concord_diagnostics.dart';
import 'package:fl_clash/core/desktop/concord_mappers.dart';
import 'package:fl_clash/core/desktop/concord_rpc.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final class _ScriptedTransport implements ConcordFrameTransport {
  final _incoming = StreamController<Uint8List>();
  late final StreamIterator<Uint8List> _reader = StreamIterator<Uint8List>(
    _incoming.stream,
  );
  final List<Map<String, Object?>> sent = [];
  final Map<String, int> subsByMethod = {};
  int _nextSub = 1;
  bool closed = false;

  void push(Map<String, Object?> msg) {
    if (!_incoming.isClosed) {
      _incoming.add(Uint8List.fromList(utf8.encode(jsonEncode(msg))));
    }
  }

  @override
  Future<Uint8List> readFrame(int maxBytes) async {
    if (await _reader.moveNext()) {
      return _reader.current;
    }
    throw const FormatException('EOF');
  }

  @override
  Future<void> writeFrame(List<int> body) async {
    final msg = Map<String, Object?>.from(jsonDecode(utf8.decode(body)) as Map);
    sent.add(msg);
    final id = msg['id'];
    final method = msg['method'] as String?;
    if (id == null || method == null) {
      return;
    }
    switch (method) {
      case 'traffic.watch':
        final sub = _nextSub++;
        subsByMethod[method] = sub;
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sub': sub,
            'snapshot': {
              'up': 30,
              'down': 40,
              'totalUp': 300,
              'totalDown': 400,
            },
          },
        });
      case 'connection.watch':
        final sub = _nextSub++;
        subsByMethod['connection.watch'] = sub;
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sub': sub,
            'snapshot': {
              'connections': [
                {
                  'id': 1,
                  'start': 1700000000000,
                  'network': 'tcp',
                  'sourceIp': '127.0.0.1',
                  'sourcePort': 50000,
                  'destinationIp': '1.1.1.1',
                  'destinationPort': 443,
                  'host': 'example.com',
                  'inboundType': 'mixed',
                  'chains': ['NodeA', 'Proxy'],
                  'rule': 'DOMAIN',
                  'rulePayload': 'example.com',
                  'ruleIndex': 0,
                  'upload': 128,
                  'download': 256,
                  'dnsQueries': [42],
                },
              ],
            },
          },
        });
      case 'dns.watch':
      case 'events.watch':
      case 'log.watch':
        final sub = _nextSub++;
        subsByMethod[method] = sub;
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'sub': sub},
        });
      case 'route.watch':
        final sub = _nextSub++;
        subsByMethod[method] = sub;
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sub': sub,
            'snapshot': {'epoch': 3, 'version': 7, 'running': true},
          },
        });
      case 'core.stats':
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'rss': 42000000},
        });
      case 'usage.take':
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'id': 9,
            'entries': [
              {
                'slot': 1700000100000,
                'app': 'curl',
                'domain': 'example.com',
                'host': 'example.com',
                'node': 'NodeA',
                'direct': false,
                'up': 1000,
                'down': 2000,
              },
            ],
          },
        });
      case 'usage.ack':
      case 'traffic.reset':
      case 'connection.close':
      case 'dns.clearCache':
      case 'core.releaseMemory':
      case 'geo.update':
      case 'provider.update':
        push({'jsonrpc': '2.0', 'id': id, 'result': <String, Object?>{}});
      case 'rule.list':
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'rules': [
              {'type': 'DOMAIN', 'payload': 'example.com', 'proxy': 'Proxy'},
              {'type': 'MATCH', 'payload': '', 'proxy': 'REJECT'},
            ],
          },
        });
      case 'provider.list':
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'providers': [
              {
                'name': 'corp',
                'type': 'Proxy',
                'vehicleType': 'HTTP',
                'count': 5,
                'path': 'providers/corp.yaml',
                'updatedAt': 1700000000000,
                'subscriptionInfo': {
                  'upload': 10,
                  'download': 20,
                  'total': 100,
                  'expire': 1800000000,
                },
              },
            ],
          },
        });
      case 'probe.outboundIp':
        push({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'url': 'https://www.cloudflare.com/cdn-cgi/trace',
            'body': 'ip=203.0.113.5\nloc=US\n',
            'delay': 55,
            'chains': ['NodeA'],
            'epoch': 3,
            'version': 7,
          },
        });
      default:
        push({'jsonrpc': '2.0', 'id': id, 'result': <String, Object?>{}});
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    await _reader.cancel();
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}

void main() {
  test('scrubs panel tokens and private keys in concordLogEntryToLog', () {
    final log = concordLogEntryToLog({
      'level': 'warn',
      'time': 1700000000000,
      'text':
          'auth failed token=mtx_secretToken123 -----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----',
    });
    expect(log.logLevel, LogLevel.warning);
    expect(log.payload, isNot(contains('mtx_secretToken123')));
    expect(log.payload, contains('mtx_…'));
    expect(log.payload, contains('<private-key>'));
  });

  test('a refused connection never names the group that refused it', () {
    final refused = concordConnectionToTrackerInfo({
      'id': 1,
      'chains': ['REJECT', concordRefusalGroup],
      'rule': 'IPCIDR',
      'rulePayload': '10.0.0.0/8',
    });
    expect(refused.chains, ['REJECT']);
    final gone = concordConnectionToTrackerInfo({
      'id': 2,
      'chains': ['REJECT', concordBlockedGroup, 'Myntra'],
    });
    expect(gone.chains, ['REJECT', 'Myntra']);
    expect('$refused', isNot(contains(concordRefusalGroup)));
    final log = concordLogEntryToLog({
      'text':
          '[UDP] a --> b match IPCIDR(10.0.0.0/8) using '
          '$concordRefusalGroup[REJECT]',
    });
    expect(log.payload, '[UDP] a --> b match IPCIDR(10.0.0.0/8) using REJECT');
  });

  test('nothing the Core says names a group it alone was given', () {
    for (final group in [
      concordRefusalGroup,
      concordSiteGroup(SiteGroupKind.server, 'A'),
      concordServersGroup,
      concordDownloadGroup,
      concordFirstListGroup,
      '$concordRefusalGroup 12',
    ]) {
      expect(withoutConcordInnerGroups('using $group[HK 1]'), 'using HK 1');
      expect(
        withoutConcordInnerGroups('$group has no server'),
        'has no server',
      );
      final info = concordConnectionToTrackerInfo({
        'id': 1,
        'chains': ['HK 1', group],
        'failure': {'kind': 'dial', 'message': '$group: refused'},
      });
      expect(info.chains, ['HK 1']);
      expect(info.failure?.message, ': refused');
    }
  });

  test('nothing names the group that stands for where a site goes', () {
    final group = concordSiteGroup(SiteGroupKind.server, 'US, LA [1]');
    final info = concordConnectionToTrackerInfo({
      'id': 1,
      'chains': ['US, LA [1]', group],
      'rule': 'DomainSuffix',
      'rulePayload': 'a.example',
    });
    expect(info.chains, ['US, LA [1]']);
    String textOf(String text) => concordLogEntryToLog({'text': text}).payload;
    expect(
      textOf('a --> b match DomainSuffix(a.example) using $group[US, LA [1]]'),
      'a --> b match DomainSuffix(a.example) using US, LA [1]',
    );
    expect(
      textOf('dial $group (match DomainSuffix/a.example) a --> b error: no'),
      'dial (match DomainSuffix/a.example) a --> b error: no',
    );
  });

  test(
    'streams Unit G+H telemetry, connections, DNS, logs, events, probes and dispatches CoreMethods',
    () async {
      final transport = _ScriptedTransport();
      final rpc = ConcordRpcClient(transport);
      final events = <CoreEvent>[];
      final bridge = ConcordTelemetryBridge(rpc, emit: events.add);
      addTearDown(() async {
        await bridge.close();
        await rpc.close();
      });

      await bridge.start();
      expect(bridge.getTraffic(), const Traffic(up: 30, down: 40));
      expect(bridge.getTotalTraffic(), const Traffic(up: 300, down: 400));
      expect(bridge.getConnectionCount(), 1);
      expect(bridge.getConnections().single.metadata.host, 'example.com');

      final memory = await bridge.getMemoryStats();
      expect(memory.rss, 42000000);

      final nodes = await bridge.getNodeTraffic();
      expect(nodes['NodeA']?.upload, 1000);
      expect(nodes['NodeA']?.download, 2000);
      expect(nodes['NodeA']?.quarterHours[1700000100], 3000);
      final usage = events.singleWhere((e) => e.type == CoreEventType.usage);
      expect((usage.data as List).cast<Map>().single['domain'], 'example.com');
      expect(
        transport.sent.any(
          (m) => m['method'] == 'usage.ack' && (m['params'] as Map)['id'] == 9,
        ),
        isTrue,
      );

      final rules = RuleTable.fromJson(await bridge.getRulesRaw());
      expect(rules.length, 2);
      expect(rules.holds(0, type: 'DOMAIN', payload: 'example.com'), isTrue);

      final route = await bridge.watchRoute(true);
      expect(route.coreEpoch, 3);
      expect(route.routeVersion, 7);
      expect(route.running, isTrue);

      final outbound = await bridge.outboundIp(
        const OutboundIpParams(
          proxyName: 'NodeA',
          urls: ['https://www.cloudflare.com/cdn-cgi/trace'],
          timeout: 5000,
        ),
      );
      expect(outbound.chains, ['NodeA']);
      expect(outbound.coreEpoch, 3);

      // Push connection delta with opened + counters + closed in same batch
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['connection.watch'],
          'seq': 1,
          'data': [
            {
              'opened': [
                {
                  'id': 2,
                  'start': 1700000001000,
                  'network': 'tcp',
                  'sourceIp': '127.0.0.1',
                  'sourcePort': 50001,
                  'destinationPort': 443,
                  'host': 'failed.example',
                  'inboundType': 'mixed',
                  'chains': ['NodeA'],
                  'rule': 'MATCH',
                  'rulePayload': '',
                  'upload': 0,
                  'download': 0,
                  'failure': {'kind': 'timeout', 'message': 'dial timeout'},
                },
              ],
              'counters': [
                {'id': 1, 'upload': 512, 'download': 1024},
              ],
              'closed': [1, 2],
              'ended': [
                {
                  'id': 1,
                  'reason': 'finished',
                  'endedAt': 1700000002000,
                  'message': '',
                },
              ],
            },
          ],
        },
      });

      // Push DNS, log, and events.watch notifications
      await bridge.startLog(level: LogLevel.info);
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['dns.watch'],
          'seq': 1,
          'data': [
            {
              'id': 42,
              'domain': 'example.com',
              'type': 'A',
              'initiator': 'app',
              'upstream': '1.1.1.1',
              'cached': false,
              'answers': ['93.184.216.34'],
              'rcode': 'NOERROR',
              'delay': 12,
              'time': 1700000000500,
            },
          ],
        },
      });
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['log.watch'],
          'seq': 1,
          'data': [
            {
              'level': 'info',
              'time': 1700000000600,
              'text': 'hello mtx_secret1',
            },
          ],
        },
      });
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['events.watch'],
          'seq': 1,
          'data': [
            {
              'type': 'resourceUpdate',
              'kind': 'geo',
              'name': 'MMDB',
              'phase': 'updated',
            },
            {
              'type': 'resourceUpdate',
              'kind': 'proxyProvider',
              'name': 'corp',
              'phase': 'updated',
            },
            {'type': 'dialerLoop', 'name': 'LoopNode'},
          ],
        },
      });

      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bridge.getConnectionCount(), 0);
      final requestEvent = events.firstWhere(
        (e) => e.type == CoreEventType.request,
      );
      final decodedRequest = TrackerInfo.fromJson(
        Map<String, dynamic>.from(requestEvent.data as Map),
      );
      expect(decodedRequest.metadata.host, 'failed.example');
      expect(decodedRequest.failure?.kind, ConnectionFailureKind.timeout);
      expect(events.any((e) => e.type == CoreEventType.requestTraffic), isTrue);
      final dnsEvent = events.firstWhere((e) => e.type == CoreEventType.dns);
      final decodedDns = DnsQuery.fromJson(
        Map<String, dynamic>.from(dnsEvent.data as Map),
      );
      expect(decodedDns.domain, 'example.com');
      expect(events.any((e) => e.type == CoreEventType.geoUpdate), isTrue);
      expect(
        events.any((e) => e.type == CoreEventType.loaded && e.data == 'corp'),
        isTrue,
      );
      expect(
        events.any(
          (e) => e.type == CoreEventType.dialerLoop && e.data == 'LoopNode',
        ),
        isTrue,
      );
      final logEvent = events.firstWhere((e) => e.type == CoreEventType.log);
      expect((logEvent.data as Map)['Payload'], 'hello mtx_…');

      // Verify CoreMethod dispatch adapter
      final memMap = await dispatchConcordTelemetryMethod(
        bridge,
        method: CoreMethod.coreMemory,
      );
      expect((memMap as Map)['rss'], 42000000);
      final speedMap = await dispatchConcordTelemetryMethod(
        bridge,
        method: CoreMethod.trafficCurrent,
      );
      expect((speedMap as Map)['up'], 30);
    },
  );

  test(
    'covers all ConcordTelemetryBridge methods, mappers, resyncs and CoreMethod dispatch',
    () async {
      final transport = _ScriptedTransport();
      final rpc = ConcordRpcClient(transport);
      final events = <CoreEvent>[];
      final bridge = ConcordTelemetryBridge(rpc, emit: events.add);
      addTearDown(() async {
        await bridge.close();
        await rpc.close();
      });

      await bridge.start();

      await bridge.invokeMethod(CoreMethod.coreGc);
      await bridge.invokeMethod(CoreMethod.trafficTotal);
      await bridge.invokeMethod(CoreMethod.trafficReset);
      await bridge.getNodeTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final rates = await bridge.invokeMethod(CoreMethod.trafficNodes) as Map;
      expect((rates['NodeA'] as Map)['down'], greaterThan(2000));
      await bridge.invokeMethod(CoreMethod.connectionList);
      expect(await bridge.invokeMethod(CoreMethod.connectionCount), 1);
      await bridge.invokeMethod(CoreMethod.connectionClose, '1');
      await bridge.invokeMethod(CoreMethod.connectionCloseAll);
      await bridge.invokeMethod(CoreMethod.connectionReset);
      await bridge.invokeMethod(CoreMethod.dnsClearCache);
      await bridge.invokeMethod(CoreMethod.logStart);
      await bridge.invokeMethod(CoreMethod.logStop);
      await bridge.invokeMethod(CoreMethod.ruleList);
      await bridge.invokeMethod(CoreMethod.geoUpdate, 'MMDB');
      await bridge.invokeMethod(CoreMethod.routeWatch, {'watch': true});
      await bridge.invokeMethod(CoreMethod.routeCheck, {'routes': <Object?>[]});
      await bridge.invokeMethod(CoreMethod.probeOutboundIp, {
        'proxyName': 'NodeA',
        'urls': ['https://example.com'],
        'timeout': 3000,
      });
      await expectLater(
        bridge.invokeMethod(CoreMethod.coreInit),
        throwsUnsupportedError,
      );

      expect(bridge.getConnectionsWith((items) => items.length), 1);

      // Trigger resync & dropped counters across streams
      await bridge.startLog(level: LogLevel.debug);
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['dns.watch'],
          'seq': 1,
          'dropped': 2,
          'data': [],
        },
      });
      transport.push({
        'jsonrpc': '2.0',
        'method': r'$/event',
        'params': {
          'sub': transport.subsByMethod['log.watch'],
          'seq': 1,
          'dropped': 4,
          'data': [],
        },
      });
      for (final key in [
        'traffic.watch',
        'connection.watch',
        'events.watch',
        'route.watch',
      ]) {
        final sub = transport.subsByMethod[key];
        if (sub != null) {
          transport.push({
            'jsonrpc': '2.0',
            'method': r'$/event',
            'params': {'sub': sub, 'seq': 99, 'resync': true},
          });
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(bridge.droppedDns, 2);
      expect(bridge.droppedLogs, 4);

      // Mapper edge cases
      final conn = concordConnectionToTrackerInfo(
        {
          'id': 7,
          'start': 1700000000000,
          'network': 'udp',
          'dnsMode': 'fake-ip',
          'sourceIp': '127.0.0.1',
          'sourcePort': 1234,
          'destinationIp': '8.8.8.8',
          'destinationPort': 53,
          'sniffHost': 'dns.google',
          'chains': ['NodeA'],
          'timing': {
            'accepted': 1700000000000,
            'dnsStart': 1,
            'dnsEnd': 2,
            'routed': 3,
            'dialStart': 4,
            'connected': 5,
            'tls': 6,
            'dialEnd': 7,
          },
        },
        end: concordConnectionEndToModel({
          'reason': 'finished',
          'endedAt': 1700000001000,
          'message': 'ok',
        }),
      );
      expect(conn.metadata.dnsMode, DnsMode.fakeIp);
      expect(conn.timing?.connected, 5);
      expect(conn.end?.reason, ConnectionEndReason.finished);
      expect(
        [
          for (final reason in ['local', 'closed', 'something new'])
            concordConnectionEndToModel({'reason': reason}).reason,
        ],
        [
          ConnectionEndReason.local,
          ConnectionEndReason.core,
          ConnectionEndReason.error,
        ],
      );

      expect(
        concordLogEntryToLog({'level': 'trace', 'text': 'a'}).logLevel,
        LogLevel.debug,
      );
      expect(
        concordLogEntryToLog({'level': 'error', 'text': 'b'}).logLevel,
        LogLevel.error,
      );
      expect(
        concordLogEntryToLog({'level': 'silent', 'text': 'c'}).logLevel,
        LogLevel.silent,
      );
      expect(
        concordCoreEventToEvents({
          'type': 'delay',
          'name': 'NodeA',
          'url': 'https://example.com',
          'delay': 42,
        }).single.type,
        CoreEventType.delay,
      );
      expect(
        concordCoreEventToEvents({
          'type': 'resourceUpdate',
          'kind': 'geo',
          'name': 'MMDB',
          'phase': 'failed',
          'error': 'timeout',
        }).single.type,
        CoreEventType.geoUpdate,
      );
    },
  );

  test('each way the Core says a dial failed has a name', () {
    for (final MapEntry(key: said, value: kind) in {
      'timeout': ConnectionFailureKind.timeout,
      'rejected': ConnectionFailureKind.refused,
      'dial': ConnectionFailureKind.unreachable,
      'dns': ConnectionFailureKind.dns,
      'tls': ConnectionFailureKind.handshake,
      'protocol': ConnectionFailureKind.handshake,
      'failed': ConnectionFailureKind.other,
    }.entries) {
      final info = concordConnectionToTrackerInfo({
        'id': 1,
        'start': 1,
        'failure': {'kind': said, 'message': said},
      });
      expect(info.failure?.kind, kind, reason: said);
    }
  });

  test('a refused certificate says what is wrong with it', () {
    ConnectionFailure? read(Map<String, Object?> failure) =>
        concordConnectionToTrackerInfo({
          'id': 1,
          'start': 1,
          'failure': failure,
        }).failure;
    for (final MapEntry(key: code, value: kind) in {
      'certificate_expired': ConnectionFailureKind.certificateExpired,
      'certificate_wrong_name': ConnectionFailureKind.certificateWrongName,
      'certificate_untrusted': ConnectionFailureKind.certificateUntrusted,
      'certificate_wrong_pin': ConnectionFailureKind.certificateWrongPin,
      'certificate_broken': ConnectionFailureKind.certificateBroken,
      'ech_key_rejected': ConnectionFailureKind.echKeyRejected,
      'a_code_of_a_later_core': ConnectionFailureKind.handshake,
      7: ConnectionFailureKind.handshake,
      null: ConnectionFailureKind.handshake,
    }.entries) {
      final failure = read({'kind': 'tls', 'message': 'why', 'code': ?code});
      expect(failure?.kind, kind, reason: '$code');
      expect(failure?.message, 'why');
    }
    expect(
      read({'kind': 'a_later_kind', 'code': 'x'})?.kind,
      ConnectionFailureKind.other,
    );
  });
}
