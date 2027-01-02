import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/bridge/api/icons.dart' as wire;
import 'package:myntra_native/src/real/icons.dart';
import 'package:myntra_native/testing.dart';

import 'contract/icons.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => iconsContract(_FakeRig.new));
  group('real', () => iconsContract(() => _RealRig(system)));

  test('the process and the size reach the system side', () async {
    system.icons['/bin/a'] = (kind: AppIconKind.none, file: null);
    await RealIcons().find('/bin/a', pid: 7, pixels: 104);
    expect(system.asked, ('/bin/a', 7, 104));
  });

  test('a panic on the system side is a failure like any other', () async {
    system.failure = PanicException('index out of bounds');
    await expectLater(
      RealIcons().find('', pixels: 64),
      failsWith('native.panic'),
    );
  });
}

final class _FakeRig implements IconsRig {
  @override
  final FakeIcons icons = FakeIcons();

  @override
  void put(String program, AppIcon icon) => icons.icons[program] = icon;

  @override
  void failNext(String code) =>
      icons.failNext(NativeFailure(FailureKind.other, code));
}

final class _RealRig implements IconsRig {
  _RealRig(this._system) {
    _system.icons.clear();
  }

  final _Wire _system;

  @override
  final AppIcons icons = RealIcons();

  @override
  void put(String program, AppIcon icon) => _system.icons[program] = icon;

  @override
  void failNext(String code) => _system.failure = wire.Failure(
    kind: wire.FailureKind.other,
    code: code,
    detail: '',
  );
}

final class _Wire extends PlayedWire {
  final Map<String, AppIcon> icons = {};
  Exception? failure;
  (String, int?, int)? asked;

  @override
  Future<wire.AppIcon> crateApiIconsAppIcon({
    required String program,
    int? pid,
    required int pixels,
  }) async {
    asked = (program, pid, pixels);
    final failure = this.failure;
    this.failure = null;
    if (failure != null) {
      throw failure;
    }
    final icon = icons[program]!;
    return wire.AppIcon(
      kind: wire.AppIconKind.values.byName(icon.kind.name),
      file: icon.file,
    );
  }
}
