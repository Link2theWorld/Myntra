import 'dart:io';
import 'dart:isolate';

/// Ends the program after [limit], whatever it is doing then: the isolate that waits
/// is another one, so even an interface that hangs does not stop it.
Future<void> endAfter(Duration limit) async {
  await Isolate.spawn(_end, limit.inMicroseconds, debugName: 'deadline');
}

void _end(int microseconds) {
  sleep(Duration(microseconds: microseconds));
  // `exit` would wait for what hangs.
  Process.killPid(pid, ProcessSignal.sigkill);
}
