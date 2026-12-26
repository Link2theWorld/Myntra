import 'dart:io';

import 'package:fl_clash/common/path.dart';

import '../drive/core_drive.dart';
import '../exam/exam.dart';

/// Every rule ends at a group named Myntra, which this profile brings along.
Future<void> ownGroup(Exam<CoreDrive> exam) async {
  final profile = File(await appPath.getProfilePath('1'));
  await profile.writeAsString('''
proxies:
  - ${exam.a.entry}
proxy-groups:
  - {name: Myntra, type: select, proxies: [DIRECT, ${exam.a.name}]}
rules: ['MATCH,DIRECT']
''');
  try {
    await exam.connect();
    await exam.rest(1000);
  } finally {
    // What it still dials directly would pass for a leak of the next moment.
    await exam.drive.killCore();
    await exam.drive.serve([exam.a.entry, exam.b.entry]);
  }
}
