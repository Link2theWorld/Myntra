import '../drive/core_drive.dart';
import '../exam/exam.dart';

/// The router's name server is on the local network, so the TUN's route does
/// not take it, and it hands every question on to the provider.
Future<void> routerDns(Exam<CoreDrive> exam) async {
  final router = exam.adapter.resolver;
  await Future.wait([for (var i = 0; i < 4; i++) exam.probes.askName(router)]);
  await exam.connect();
  for (var i = 0; i < 5; i++) {
    await exam.probes.askName(router);
  }
}
