import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/common/panel_pairing_issue.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/backup_and_restore.dart';
import 'package:fl_clash/views/backup_pairings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';

import '../helpers/fake_panel.dart';
import '../helpers/host_scaffold.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _cheap = PanelPairingsKdf(memoryKiB: 64, iterations: 1, parallelism: 1);
const _password = 'long enough';

final _ssh = PanelServer(
  id: 'tokyo',
  name: 'Tokyo',
  transport: PanelTransport.ssh,
  sshHost: '203.0.113.7',
  sshUser: 'mintyx-link',
  sshHostKey: fakeSshHostKey,
  panelAddress: '127.0.0.1:8088',
);

const _direct = PanelServer(
  id: 'home',
  name: 'Home',
  url: 'https://panel.example.com',
  fingerprint: fakePanelCertificate,
);

final _secret = const PanelSecrets(token: fakePanelToken).encode();

const _dav = DAVProps(
  uri: 'https://dav.example.com/remote',
  user: 'alice',
  password: 'secret',
  fileName: 'custom.zip',
);

class _SavingPicker extends FilePickerPlatform {
  final saved = <String>[];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saved.add(fileName);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late FakeSecretStore store;

  setUp(() {
    store = FakeSecretStore();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        secretStoreProvider.overrideWithValue(store),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1200, 1400);
    container.listen(davSettingProvider, (_, _) {}, fireImmediately: true);
  });

  tearDown(() => container.dispose());

  void useLargeView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpOpener(
    WidgetTester tester,
    Future<void> Function(BuildContext context) open,
  ) async {
    useLargeView(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: Builder(
            builder: (context) => HostScaffold(
              body: TextButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String title) => find.descendant(
    of: find.widgetWithText(FormRow, title),
    matching: find.byType(TextFormField),
  );

  Finder banner(String message) => find.descendant(
    of: find.byType(ErrorBanner),
    matching: find.text(message),
  );

  bool switchedOn(WidgetTester tester) => tester
      .widget<Switch>(
        find.descendant(
          of: find.byType(BackupPairingsForm),
          matching: find.byType(Switch),
        ),
      )
      .value;

  group('BackupPairingsForm', () {
    late List<BackupPairingsChoice?> chosen;

    setUp(() => chosen = []);

    Future<void> pumpForm(WidgetTester tester) => pumpOpener(
      tester,
      (context) async => chosen.add(
        await showFormSheet<BackupPairingsChoice>(
          context: context,
          builder: (_) => const BackupPairingsForm(),
        ),
      ),
    );

    Future<void> submit(WidgetTester tester) async {
      await tester.tap(
        find.widgetWithText(TextButton, currentAppLocalizations.backup),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('leaves the pairings out unless asked', (tester) async {
      await pumpForm(tester);
      final l = currentAppLocalizations;

      expect(switchedOn(tester), isFalse);
      expect(find.text(l.backupPassword), findsNothing);
      await submit(tester);

      expect(chosen.single?.password, isNull);
      expect(chosen.single, isNotNull);
    });

    testWidgets('takes a password of eight characters typed twice', (
      tester,
    ) async {
      await pumpForm(tester);
      final l = currentAppLocalizations;
      await tester.tap(find.text(l.backupPanelPairings));
      await tester.pumpAndSettle();

      await tester.enterText(field(l.backupPassword), 'seven c');
      await tester.enterText(field(l.backupPasswordRepeat), 'seven c');
      await submit(tester);
      expect(banner(l.backupPasswordShort), findsOneWidget);

      await tester.enterText(field(l.backupPassword), _password);
      await tester.enterText(field(l.backupPasswordRepeat), 'long enougH');
      await submit(tester);
      expect(banner(l.backupPasswordMismatch), findsOneWidget);
      expect(chosen, isEmpty);

      await tester.enterText(field(l.backupPasswordRepeat), _password);
      await submit(tester);

      final password = chosen.single!.password!;
      expect('$password', isNot(contains(_password)));
      final opened = await tester.runAsync(() async {
        final staging = Directory.systemTemp.createTempSync('backup-form-');
        try {
          final documents = await buildPanelBackupDocuments(
            servers: [_direct],
            entries: [PanelBackupEntry(server: _direct, secret: _secret)],
            password: password,
            kdf: _cheap,
          );
          for (final MapEntry(:key, :value) in documents.entries) {
            File(join(staging.path, key)).writeAsStringSync(value);
          }
          final contents = await readPanelBackup(staging.path);
          return await openPanelPairings(
            contents.sealed!,
            BackupPassword(_password),
          );
        } finally {
          staging.deleteSync(recursive: true);
        }
      });
      expect(opened!.single.secret, _secret);
    });

    testWidgets('starts switched off every time', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(switchedOn(tester), isTrue);
      Navigator.of(tester.element(find.byType(BackupPairingsForm))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(switchedOn(tester), isFalse);
      expect(chosen, [null]);
    });
  });

  group('PanelPairingsUnlockDialog', () {
    late List<List<PanelBackupEntry>?> results;
    late List<String> attempts;

    setUp(() {
      results = [];
      attempts = [];
    });

    Future<void> pumpDialog(
      WidgetTester tester,
      Future<List<PanelBackupEntry>> Function() open,
    ) => pumpOpener(
      tester,
      (context) async => results.add(
        await showDialog<List<PanelBackupEntry>>(
          context: context,
          builder: (_) => PanelPairingsUnlockDialog(
            open: (password) {
              attempts.add('$password');
              return open();
            },
          ),
        ),
      ),
    );

    Future<void> press(WidgetTester tester, String label) async {
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pumpAndSettle();
    }

    Future<void> unlockWith(WidgetTester tester, String password) async {
      await tester.enterText(find.byType(SecretTextFormField), password);
      await press(tester, currentAppLocalizations.restore);
    }

    testWidgets('says only that a password is wrong, then opens', (
      tester,
    ) async {
      final entries = [PanelBackupEntry(server: _direct, secret: _secret)];
      var tries = 0;
      await pumpDialog(tester, () async {
        if (tries++ == 0) {
          throw const BackupException(BackupFailure.wrongPassword);
        }
        return entries;
      });
      final l = currentAppLocalizations;

      await unlockWith(tester, 'wrong horse');

      expect(find.text(l.backupPasswordWrong), findsOneWidget);
      expect(find.text(l.invalidBackupFile), findsNothing);
      expect(results, isEmpty);

      await unlockWith(tester, _password);

      expect(results, [entries]);
      expect(attempts, hasLength(2));
      expect(attempts.join(), isNot(contains('horse')));
    });

    testWidgets('a damaged backup is named as such', (tester) async {
      await pumpDialog(
        tester,
        () async => throw const BackupException(BackupFailure.invalid),
      );

      await unlockWith(tester, _password);

      expect(find.text(currentAppLocalizations.invalidBackupFile), findsOne);
      expect(results, isEmpty);
    });

    testWidgets('asks for a password before trying one', (tester) async {
      await pumpDialog(tester, () async => fail('opened'));
      final l = currentAppLocalizations;

      await press(tester, l.restore);

      expect(find.text(l.emptyTip(l.backupPassword)), findsOneWidget);
      expect(attempts, isEmpty);
    });

    testWidgets('holds every button while it opens', (tester) async {
      final opening = Completer<List<PanelBackupEntry>>();
      await pumpDialog(tester, () => opening.future);
      final l = currentAppLocalizations;
      await tester.enterText(find.byType(SecretTextFormField), _password);
      await tester.tap(find.widgetWithText(TextButton, l.restore));
      await tester.pump();

      for (final label in [l.cancel, l.restorePanelPairingsSkip, l.restore]) {
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, label))
              .onPressed,
          isNull,
          reason: label,
        );
      }

      opening.complete(const []);
      await tester.pumpAndSettle();
      expect(results, [isEmpty]);
    });

    testWidgets('skip restores without the pairings, cancel backs out', (
      tester,
    ) async {
      await pumpDialog(tester, () async => fail('opened'));
      final l = currentAppLocalizations;

      await press(tester, l.restorePanelPairingsSkip);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await press(tester, l.cancel);

      expect(results, [isEmpty, isNull]);
      expect(attempts, isEmpty);
    });
  });

  group('restoreSummary', () {
    setUp(() => loadAppLocalizations(const Locale('en')));

    test('a backup without servers reads as before', () {
      final l = currentAppLocalizations;

      expect(restoreSummary(l, PanelRestoreReport.none), l.restoreSuccess);
    });

    test('names what works and how to pair the rest again', () {
      final l = currentAppLocalizations;
      final osaka = _direct.copyWith(id: 'osaka', name: 'Osaka');
      final report = PanelRestoreReport(
        kept: 1,
        working: [_direct.copyWith(id: 'nara', name: 'Nara')],
        needsPairing: [
          (server: _ssh, issue: PanelPairingIssue.missing),
          (server: _direct, issue: PanelPairingIssue.rejected),
        ],
        unreachable: [osaka],
        notices: const {PanelRestoreNotice.unreadable},
      );

      expect(
        restoreSummary(l, report),
        [
          l.restoreSuccess,
          [
            '4 servers were added back.',
            '1 of them works.',
            '1 server was already on this computer and was left as it was.',
            l.panelRestoreUnreadable,
          ].join('\n'),
          [
            'Tokyo · ${l.panelNeedsPairing}',
            l.panelNeedsPairingSsh,
            panelRepairCommand(_ssh),
          ].join('\n'),
          [
            'Home · ${l.panelNeedsPairing}',
            l.panelNeedsPairingDirect,
          ].join('\n'),
          'Osaka · ${l.panelUnreachable}',
        ].join('\n\n'),
      );
      expect(
        panelRepairCommand(_ssh),
        startsWith('mintyx-deploy myntra -host 203.0.113.7 '),
      );
    });

    test('a newer backup and a failed save say so', () {
      final l = currentAppLocalizations;

      expect(
        restoreSummary(
          l,
          const PanelRestoreReport(
            notices: {PanelRestoreNotice.newer, PanelRestoreNotice.saveFailed},
          ),
        ),
        [
          l.restoreSuccess,
          [l.panelRestoreNewer, l.panelListSaveFailed].join('\n'),
        ].join('\n\n'),
      );
    });
  });

  group('BackupAndRestore', () {
    late _SavingPicker picker;

    setUp(() {
      final previous = FilePickerPlatform.instance;
      picker = _SavingPicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
    });

    Future<void> pumpPage(WidgetTester tester, {DAVProps? dav}) async {
      useLargeView(tester);
      await mockPreferences({
        'panel_servers': json.encode([_ssh]),
      });
      if (dav != null) {
        container.read(davSettingProvider.notifier).update((_) => dav);
      }
      container.read(panelServersProvider);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: BackupAndRestore()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> backUpAndClose(WidgetTester tester, Finder button) async {
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.byType(BackupPairingsForm), findsOneWidget);
      expect(switchedOn(tester), isFalse);

      Navigator.of(tester.element(find.byType(BackupPairingsForm))).pop();
      await tester.pumpAndSettle();
    }

    testWidgets('asks about pairings before a local backup', (tester) async {
      await pumpPage(tester);

      final backups = find.text(currentAppLocalizations.backup);
      expect(backups, findsOneWidget);

      await backUpAndClose(tester, backups);

      expect(find.byType(BackupPairingsForm), findsNothing);
      expect(picker.saved, isEmpty);
      expect(container.read(loadingProvider(LoadingTag.backup_restore)), false);
    });

    testWidgets('asks the same before a WebDAV backup', (tester) async {
      await pumpPage(tester, dav: _dav);
      final backups = find.text(currentAppLocalizations.backup);
      expect(backups, findsNWidgets(2));

      await backUpAndClose(tester, backups.first);

      expect(container.read(loadingProvider(LoadingTag.backup_restore)), false);
    });
  });
}
