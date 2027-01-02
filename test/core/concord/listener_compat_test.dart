import 'package:fl_clash/core/concord/listener_compat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ({List<Map<String, dynamic>> listeners, List<String> rules}) settle(
    List<Map<String, dynamic>> listeners, {
    String? server,
  }) => settleConcordListeners(
    listeners,
    subRules: const {'local'},
    server: server,
  );

  test('a listener told nothing is left as it is', () {
    const plain = [
      {'name': 'a,b', 'port': 1},
      {'port': 2, 'proxy': '', 'rule': null},
    ];
    final settled = settle(plain);
    expect(settled.listeners, plain);
    expect(settled.rules, isEmpty);
  });

  test('each rule names one listener', () {
    final settled = settle(const [
      {'name': 'same', 'proxy': 'A'},
      {'name': 'same'},
      {'name': 'a/b', 'proxy': 'B'},
      {'name': 'DEFAULT-MIXED', 'proxy': 'C'},
      {'name': 'listener-4'},
      {'proxy': 'D'},
      {'name': 'fine name', 'proxy': 'E'},
    ]);
    final names = [for (final item in settled.listeners) item['name']];
    expect(names.toSet(), hasLength(names.length));
    expect(names[1], 'same');
    expect(names[4], 'listener-4');
    expect(names[6], 'fine name');
    expect(settled.rules, [
      for (final (at, to) in [(0, 'A'), (2, 'B'), (3, 'C'), (5, 'D'), (6, 'E')])
        'IN-NAME,${names[at]},$to',
    ]);
    expect('${settled.listeners}', isNot(contains('proxy')));
  });

  test('what no rule can say is refused', () {
    for (final told in const [
      {'proxy': 'A, B'},
      {'proxy': 'PASS'},
      {'rule': 'gone'},
      {'proxy': ' '},
    ]) {
      final settled = settle([
        {'name': 'in', ...told},
      ]);
      expect(settled.rules, ['IN-NAME,in,REJECT'], reason: '$told');
    }
  });

  test('a proxy comes before a rule', () {
    const both = [
      {'name': 'in', 'proxy': 'A', 'rule': 'local'},
    ];
    expect(settle(both).rules, ['IN-NAME,in,A']);
    expect(settle(both, server: 'Myntra').rules, ['IN-NAME,in,A']);
  });
}
