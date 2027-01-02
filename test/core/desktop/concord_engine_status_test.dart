import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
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
