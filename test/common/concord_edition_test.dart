import 'dart:io';

import 'package:fl_clash/common/concord_edition.dart';
import 'package:fl_clash/common/pairing_inbox.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_ssh.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  tearDown(() {
    resetConcordEditionForTest();
  });

  group('concord edition isolation', () {
    test('defaults to standard edition and switches on enable', () {
      resetConcordEditionForTest(false);
      expect(concordEdition, isFalse);
      expect(appDisplayName(), 'Myntra');
      expect(autostartEntryId(), 'Myntra');
      expect(secretStoreServiceName(), 'Myntra panel');
      expect(pairingInboxAppFolder(), 'Myntra');

      enableConcordEdition();
      expect(concordEdition, isTrue);
      expect(appDisplayName(), 'Myntra Concord');
      expect(autostartEntryId(), 'Myntra Concord');
      expect(secretStoreServiceName(), 'Myntra Concord panel');
      expect(pairingInboxAppFolder(), 'Myntra Concord');
    });

    test('isolates credential store service names across editions', () {
      resetConcordEditionForTest(false);
      expect(const WindowsCredentialStore().effectiveService, 'Myntra panel');
      expect(const MacosKeychainStore().effectiveService, 'Myntra panel');
      expect(windowsCredentialTarget('server-1'), 'Myntra panel/server-1');

      enableConcordEdition();
      expect(
        const WindowsCredentialStore().effectiveService,
        'Myntra Concord panel',
      );
      expect(
        const MacosKeychainStore().effectiveService,
        'Myntra Concord panel',
      );
      expect(
        windowsCredentialTarget('server-1'),
        'Myntra Concord panel/server-1',
      );
      expect(
        const WindowsCredentialStore(service: 'Custom').effectiveService,
        'Custom',
      );
    });

    test('isolates pairing inbox directory on Windows and macOS', () {
      final winStandard = defaultPairingInboxDir(
        environment: const {'LOCALAPPDATA': r'C:\Users\alice\AppData\Local'},
        isWindows: true,
        isMacOS: false,
        isConcord: false,
      );
      final winConcord = defaultPairingInboxDir(
        environment: const {'LOCALAPPDATA': r'C:\Users\alice\AppData\Local'},
        isWindows: true,
        isMacOS: false,
        isConcord: true,
      );
      expect(
        winStandard?.path,
        p.join(r'C:\Users\alice\AppData\Local', 'Myntra', 'pairing'),
      );
      expect(
        winConcord?.path,
        p.join(r'C:\Users\alice\AppData\Local', 'Myntra Concord', 'pairing'),
      );

      final macStandard = defaultPairingInboxDir(
        environment: const {'HOME': '/Users/alice'},
        isWindows: false,
        isMacOS: true,
        isConcord: false,
      );
      final macConcord = defaultPairingInboxDir(
        environment: const {'HOME': '/Users/alice'},
        isWindows: false,
        isMacOS: true,
        isConcord: true,
      );
      expect(
        macStandard?.path,
        '/Users/alice/Library/Application Support/Myntra/pairing',
      );
      expect(
        macConcord?.path,
        '/Users/alice/Library/Application Support/Myntra Concord/pairing',
      );
    });
  });

  group('explicit SSH proxy routing', () {
    test(
      'fails closed instead of connecting directly on malformed or REJECT proxy specs',
      () async {
        var accepted = false;
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final sub = server.listen((socket) {
          accepted = true;
          socket.destroy();
        });
        addTearDown(() async {
          await sub.cancel();
          await server.close();
        });

        for (final spec in const [
          'REJECT',
          'SOCKS5 127.0.0.1:7890',
          'PROXY invalid:0',
          'PROXY invalid:0; DIRECT',
        ]) {
          await expectLater(
            () => connectSshSocket(
              server.address.address,
              server.port,
              findProxy: (_) => spec,
              timeout: const Duration(seconds: 2),
            ),
            throwsA(
              isA<PanelSshException>().having(
                (error) => error.issue,
                'issue',
                PanelSshIssue.connection,
              ),
            ),
          );
        }
        expect(accepted, isFalse);
      },
    );
  });
}
