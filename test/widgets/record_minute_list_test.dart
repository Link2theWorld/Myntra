import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/record_minute_list.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

TrackerInfo _connection(String id, int minute) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026, 11, 21, 8, minute),
  metadata: const Metadata(network: 'tcp', host: 'example.com'),
  chains: const ['Proxy'],
  rule: 'MATCH',
  rulePayload: '',
  closedAt: DateTime.utc(2026, 11, 21, 9),
);

class _Row extends StatefulWidget {
  const _Row({required this.id, required this.created});

  final String id;
  final List<String> created;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.id);
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 40, child: Text(widget.id));
}

void main() {
  testWidgets('rows keep their state as the oldest leaves', (tester) async {
    final created = <String>[];
    var log = ConnectionLog(
      4,
    ).open([for (var i = 0; i < 4; i++) _connection('old $i', 0)]);
    final rows = ConnectionRows()..follow(log);
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      HostApp(
        home: ListenableBuilder(
          listenable: rows,
          builder: (_, _) => RecordMinuteList<String>(
            rows: rows,
            itemBuilder: (id) => _Row(id: id, created: created),
          ),
        ),
      ),
    );
    expect(created, hasLength(4));

    created.clear();
    log = log.open([_connection('new', 1)]);
    rows.update(log);
    await tester.pump();

    expect(find.text('old 0'), findsNothing);
    expect(created, ['new']);
  });
}
