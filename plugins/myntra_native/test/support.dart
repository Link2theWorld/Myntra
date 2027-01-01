import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/frb_generated.dart';

/// The system side of one part, played by a test. Each test file has one.
abstract class PlayedWire extends Fake implements NativeBridgeApi {
  void install() => NativeBridge.initMock(api: this);
}

/// Everything that was asked for has happened by then.
Future<void> settle() => pumpEventQueue();

Matcher failsWith(String code) => throwsA(
  isA<NativeFailure>().having((failure) => failure.code, 'code', code),
);
