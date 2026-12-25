import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

const _stolen = ['1.1.1.0/24', '203.0.113.0/24'];

/// A narrower route past the TUN, as another VPN adds one.
Future<void> routeStolen(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  try {
    for (final network in _stolen) {
      await Machine.addRoute(network, exam.adapter);
    }
    await exam.staysCut();
  } finally {
    for (final network in _stolen) {
      await Machine.removeRoute(network, exam.adapter);
    }
  }
  exam.phase(Duty.held);
  await exam.answers('via-A');
}
