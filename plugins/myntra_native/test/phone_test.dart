import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/phone.dart';

void main() {
  test('a phone is never asked to do what it cannot', () async {
    const MyntraNative phone = PhoneNative();
    await phone.window.show();
    await phone.window.hide();
    expect(phone.window.snapshot.isSeen, isTrue);
    expect(await phone.launch.readAutostart(), AutostartStatus.unsupported);
    expect(
      (await phone.systemProxy.restore()).outcome,
      ProxyOutcome.nothingToDo,
    );
    expect((await phone.icons.find('', pixels: 64)).kind, AppIconKind.none);
    expect(await phone.tray.dismiss(), isTrue);
    await expectLater(
      phone.channels.open(),
      throwsA(
        isA<NativeFailure>().having(
          (failure) => failure.kind,
          'kind',
          FailureKind.unsupported,
        ),
      ),
    );
  });
}
