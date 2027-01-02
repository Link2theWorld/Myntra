import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:android_file_picker/android_file_picker.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/backup.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';
import '../helpers/fake_panel.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Picker extends FilePickerPlatform {
  _Picker([this.picked]);

  final Uint8List? picked;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => switch (picked) {
    final bytes? => _PickedFile(bytes),
    null => null,
  };
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this._bytes);

  final Uint8List _bytes;

  @override
  String get name => 'backup.zip';

  @override
  Uri get uri => Uri(scheme: 'memory', path: name);

  @override
  XFile get xFile => XFile.fromData(_bytes, name: name);

  @override
  int? lengthSync() => _bytes.length;

  @override
  Future<int?> length() async => _bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_bytes);
}

/// Notes what was asked of it and reads the copy the page hands over.
class _Backups extends BackupAction {
  final options = <RestoreOption>[];
  final copies = <List<int>>[];

  @override
  Future<PanelRestoreReport?> restore(
    RestoreOption option,
    BackupFetch fetch, {
    PanelPairingsPrompt? unlockPairings,
  }) async {
    options.add(option);
    final path = (await fetch('${Directory.systemTemp.path}/picked.zip'))!;
    final copy = File(path);
    copies.add(copy.readAsBytesSync());
    copy.deleteSync();
    return const PanelRestoreReport();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _Backups backups;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('backup-page-');
    await useAppPaths(home);
  });

  tearDownAll(() => home.deleteSync(recursive: true));

  setUp(() => backups = _Backups());

  void usePicker(FilePickerPlatform picker) {
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
  }

  Future<ProviderContainer> pumpPage(
    WidgetTester tester, {
    bool keepsServers = true,
    Size size = const Size(1200, 1400),
  }) async {
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        backupActionProvider.overrideWith(() => backups),
        secretStoreProvider.overrideWithValue(
          keepsServers ? FakeSecretStore() : null,
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = size;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: BackupView()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> openRestore(WidgetTester tester) async {
    await tester.tap(find.byGlyph(AppGlyphs.importFile));
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(finder, findsWidgets);
  }

  testWidgets('offers two buttons and how a restore treats the rest', (
    tester,
  ) async {
    await pumpPage(tester);
    final l10n = currentAppLocalizations;

    expect(find.text(l10n.backupFileDesc), findsOneWidget);
    expect(find.text(l10n.backup), findsOneWidget);
    expect(find.text(l10n.restoreFromFile), findsOneWidget);
    expect(find.text(l10n.restoreStrategy), findsOneWidget);
    expect(find.textContaining('WebDAV'), findsNothing);
  });

  testWidgets('fits a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPage(tester, size: const Size(320, 640));

    expect(tester.takeException(), isNull);
    final buttons = [
      for (final glyph in [AppGlyphs.export, AppGlyphs.importFile])
        tester.getSize(find.widgetWithGlyph(Card, glyph)),
    ];
    expect(buttons.first, buttons.last);
  });

  for (final (option, label) in [
    (RestoreOption.all, 'Restore all data'),
    (RestoreOption.onlyProfiles, 'Restore profiles only'),
    (RestoreOption.onlyServers, 'Restore servers only'),
  ]) {
    testWidgets('"$label" restores $option from a copy of the file', (
      tester,
    ) async {
      usePicker(_Picker(Uint8List.fromList([1, 2, 3])));
      await pumpPage(tester);
      final l10n = currentAppLocalizations;

      await openRestore(tester);
      await tester.tap(find.text(label));
      await waitFor(
        tester,
        find.textContaining(l10n.restoreSuccess, findRichText: true),
      );

      expect(backups.options, [option]);
      expect(backups.copies, [
        [1, 2, 3],
      ]);
    });
  }

  testWidgets('offers no servers-only restore where no pairing can be kept', (
    tester,
  ) async {
    await pumpPage(tester, keepsServers: false);

    await openRestore(tester);

    expect(find.text('Restore all data'), findsOneWidget);
    expect(find.text('Restore servers only'), findsNothing);
  });

  testWidgets('restores nothing when no file was picked', (tester) async {
    usePicker(_Picker());
    final container = await pumpPage(tester);

    await openRestore(tester);
    await tester.tap(find.text('Restore all data'));
    await tester.pumpAndSettle();

    expect(backups.options, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(container.read(loadingProvider(LoadingTag.backup_restore)), false);
  });

  testWidgets('keeps the picked way to treat what is here', (tester) async {
    final container = await pumpPage(tester);
    final l10n = currentAppLocalizations;
    RestoreStrategy strategy() =>
        container.read(appSettingProvider).restoreStrategy;
    container.listen(appSettingProvider, (_, _) {});
    expect(strategy(), RestoreStrategy.compatible);

    await tester.tap(find.text(l10n.restoreStrategy));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.restoreStrategyOverride).last);
    await tester.pumpAndSettle();

    expect(strategy(), RestoreStrategy.override);
  });

  testWidgets('shows an Android file picker failure', (tester) async {
    final picker = FilePickerAndroid();
    usePicker(picker);
    final messenger = tester.binding.defaultBinaryMessenger;
    const message =
        'Can\'t find a valid activity to handle the request. '
        'Make sure you have a file explorer installed.';
    messenger.setMockMethodCallHandler(
      picker.methodChannel,
      (_) =>
          throw PlatformException(code: 'explorer_not_found', message: message),
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(picker.methodChannel, null),
    );
    await pumpPage(tester);

    await openRestore(tester);
    await tester.tap(find.text('Restore all data'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining(message, findRichText: true), findsOne);
    expect(backups.options, isEmpty);
  });
}
