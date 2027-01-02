import 'package:fl_clash/desktop/tray/menu.dart';
import 'package:fl_clash/desktop/tray/presenter.dart';
import 'package:fl_clash/desktop/tray/status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'support.dart';

void main() {
  late FakeTray tray;
  late List<TrayAction> actions;
  late List<Object> failures;
  late TrayPresenter presenter;

  TrayPicture picture(TrayStatus status) =>
      trayPicture(status, words, TraySystem.macOS, assets: '/assets');

  setUp(() {
    tray = FakeTray();
    actions = [];
    failures = [];
    presenter = TrayPresenter(
      tray,
      onAction: actions.add,
      onFailure: (error, _) => failures.add(error),
    );
  });

  test('a picture has the icon, the text and the rows of its state', () {
    const connected = TrayStatus(isConnected: true, takesWholeComputer: true);
    final color = picture(connected);
    expect(color.icon, '/assets/assets/images/tray/unix/status_3.png');
    expect(color.template, isFalse);
    expect(color.label, 'Myntra');
    expect(color.rows, trayRows(connected, words));

    final template = trayPicture(
      connected,
      words,
      TraySystem.macOS,
      assets: '/assets',
      isMonochrome: true,
    );
    expect(template.icon, '/assets/assets/images/tray/macos/status_1.png');
    expect(template.template, isTrue);

    final windows = trayPicture(
      connected,
      words,
      TraySystem.windows,
      assets: r'C:\assets',
      isMonochrome: true,
    );
    expect(windows.icon, r'C:\assets\assets\images\tray\windows\status_3.ico');
    expect(windows.template, isFalse);
  });

  test('the same picture goes out once', () async {
    presenter
      ..update(picture(const TrayStatus()))
      ..update(picture(const TrayStatus()));
    await pumpEventQueue();
    presenter.update(picture(const TrayStatus()));
    await pumpEventQueue();
    expect(tray.calls, ['present']);
    presenter.update(picture(const TrayStatus(isConnected: true)));
    await pumpEventQueue();
    expect(tray.calls, ['present', 'present']);
  });

  test('after a failure the same picture goes out again', () async {
    tray.failNext();
    presenter.update(picture(const TrayStatus()));
    await pumpEventQueue();
    expect(failures, hasLength(1));
    expect(tray.picture, isNull);
    presenter.update(picture(const TrayStatus()));
    await pumpEventQueue();
    expect(tray.picture, picture(const TrayStatus()));
    expect(failures, hasLength(1));
  });

  test('a picture takes the speed of now along', () async {
    const speed = (up: '1 B/s', down: '2 B/s');
    presenter
      ..update(picture(const TrayStatus()))
      ..setSpeed(speed)
      ..setSpeed(speed);
    await pumpEventQueue();
    expect(tray.calls, ['present', 'setSpeed']);
    presenter.update(picture(const TrayStatus(isConnected: true)));
    await pumpEventQueue();
    expect(tray.speed, speed);
    presenter.setSpeed(null);
    expect(tray.speed, isNull);
  });

  test('a click and a choice become actions', () async {
    presenter.update(picture(const TrayStatus(isConnected: true)));
    await pumpEventQueue();
    tray
      ..click()
      ..choose('disconnect')
      ..choose('route.china')
      ..choose('exit');
    await pumpEventQueue();
    expect(actions, [
      TrayAction.show,
      TrayAction.disconnect,
      TrayAction.routeChina,
      TrayAction.exit,
    ]);
    expect(TrayAction.of('of an older version'), isNull);
  });

  test('on the way out nothing comes back', () async {
    presenter.update(picture(const TrayStatus()));
    await pumpEventQueue();
    expect(await presenter.dismiss(), isTrue);
    presenter
      ..update(picture(const TrayStatus(isConnected: true)))
      ..setSpeed((up: '1 B/s', down: '2 B/s'));
    tray.click();
    await pumpEventQueue();
    expect(tray.calls, ['present', 'dismiss']);
    expect(actions, isEmpty);
    expect(failures, isEmpty);
  });

  test('a picture that meets the end on its way is no failure', () async {
    tray.delay = const Duration(milliseconds: 20);
    presenter.update(picture(const TrayStatus()));
    await presenter.dismiss();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(failures, isEmpty);
  });
}
