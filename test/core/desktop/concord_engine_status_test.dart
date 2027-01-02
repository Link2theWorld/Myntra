import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/method.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ConcordServiceFault fault(Map<String, Object?> more) =>
      ConcordEngineStatus.fromJson({
        'state': 'running',
        'faults': [
          {'service': 'tun', 'reason': 'other', 'message': 'why', ...more},
        ],
      }).faults.single;

  test('a fault tells of the filter service by its code, or as 0.1.1 did', () {
    expect(fault({'code': 'filter_service_off'}).lacksFilterService, isTrue);
    expect(fault({'message': 'BFE 服务没有运行'}).lacksFilterService, isTrue);
    for (final more in [
      const <String, Object?>{},
      {'code': 'a_code_of_a_later_core', 'more': 1},
      {'code': 7},
    ]) {
      expect(fault(more).lacksFilterService, isFalse, reason: '$more');
    }
  });

  test('only a TUN whose lock another program holds needs a new Core', () {
    const taken = {'message': '这个名字的网卡已经有了，是另一个正开着的核心'};
    for (final (more, needed) in [
      (taken, true),
      ({...taken, 'service': 'mixed'}, false),
      ({'message': '这个名字的网卡已经有了'}, false),
    ]) {
      final status = ConcordEngineStatus.fromJson({
        'state': 'running',
        'faults': [
          {'service': 'tun', 'reason': 'other', ...more},
        ],
      });
      final error = CoreMethodException(
        code: coreServiceFaultCode,
        message: 'why',
        details: status,
      );
      expect(concordNeedsNewCore(error), needed, reason: '$more');
    }
    expect(concordNeedsNewCore(StateError('why')), isFalse);
  });

  test('a state a later Core adds is no run', () {
    for (final state in ['a_later_state', 7, null]) {
      final status = ConcordEngineStatus.fromJson({
        'state': state,
        'more': true,
      });
      expect(status.phase, ConcordEnginePhase.initialized, reason: '$state');
      expect(status.isReady, isFalse);
    }
    expect(ConcordEngineStatus.fromJson({'state': 'running'}).isReady, isTrue);
  });
}
