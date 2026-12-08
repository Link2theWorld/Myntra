import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/panel_pairing_issue.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('panelPairingIssueOf', () {
    test('missing credentials need pairing again', () {
      expect(
        panelPairingIssueOf(const PanelTokenMissingException()),
        PanelPairingIssue.missing,
      );
    });

    test('rejected credentials need pairing again', () {
      expect(
        panelPairingIssueOf(const PanelException(status: 401)),
        PanelPairingIssue.rejected,
      );
      expect(
        panelPairingIssueOf(const PanelSshException(PanelSshIssue.authFailed)),
        PanelPairingIssue.rejected,
      );
      expect(
        panelPairingIssueOf(const PanelSshException(PanelSshIssue.invalidKey)),
        PanelPairingIssue.rejected,
      );
    });

    test('a changed host key or certificate needs pairing again', () {
      expect(
        panelPairingIssueOf(
          const PanelSshException(PanelSshIssue.hostKeyMismatch),
        ),
        PanelPairingIssue.hostKeyChanged,
      );
      expect(
        panelPairingIssueOf(
          const PanelCertificateException(presented: 'new', pinned: 'old'),
        ),
        PanelPairingIssue.hostKeyChanged,
      );
    });

    test('a server that cannot be reached stays unreachable', () {
      for (final error in <Object>[
        const PanelSshException(PanelSshIssue.connection),
        const PanelSshException(PanelSshIssue.channelFailed),
        const PanelException(status: 500),
        const PanelException(status: 403),
        const PanelCertificateException(presented: 'unknown'),
        const SocketException('refused'),
        TimeoutException('slow'),
      ]) {
        expect(panelPairingIssueOf(error), isNull, reason: '$error');
      }
    });
  });

  group('panelRepairCommand', () {
    const server = PanelServer(
      id: 's1',
      name: 'Tokyo',
      transport: PanelTransport.ssh,
      sshHost: '203.0.113.7',
    );

    test('names the stored host and leaves the default port out', () {
      expect(
        panelRepairCommand(server, windows: false),
        'mintyx-deploy myntra -host 203.0.113.7 -name Tokyo -no-client',
      );
    });

    test('names a port other than 22', () {
      expect(
        panelRepairCommand(server.copyWith(sshPort: 2222), windows: false),
        'mintyx-deploy myntra -host 203.0.113.7 -port 2222 -name Tokyo '
        '-no-client',
      );
    });

    test('quotes a name a shell would split', () {
      expect(
        panelRepairCommand(server.copyWith(name: "Bob's box"), windows: false),
        "mintyx-deploy myntra -host 203.0.113.7 -name 'Bob'\\''s box' "
        '-no-client',
      );
      expect(
        panelRepairCommand(server.copyWith(name: "Bob's box"), windows: true),
        "mintyx-deploy myntra -host 203.0.113.7 -name 'Bob''s box' -no-client",
      );
      expect(
        panelRepairCommand(server.copyWith(name: 'Zürich 1'), windows: false),
        "mintyx-deploy myntra -host 203.0.113.7 -name 'Zürich 1' -no-client",
      );
    });

    test('quotes a host a shell would not take as it is', () {
      expect(
        panelRepairCommand(
          server.copyWith(sshHost: '[2001:db8::7]'),
          windows: false,
        ),
        "mintyx-deploy myntra -host '[2001:db8::7]' -name Tokyo -no-client",
      );
    });

    test('leaves an empty name to the deployer', () {
      expect(
        panelRepairCommand(server.copyWith(name: ' '), windows: false),
        'mintyx-deploy myntra -host 203.0.113.7 -no-client',
      );
    });
  });

  group('panelRepairHint', () {
    final l = lookupAppLocalizations(const Locale('en'));

    test('gives an SSH server the command that pairs it again', () {
      const server = PanelServer(
        id: 's1',
        name: 'Tokyo',
        transport: PanelTransport.ssh,
        sshHost: '203.0.113.7',
        sshPort: 2222,
      );

      expect(panelRepairHint(l, server), (
        text: l.panelNeedsPairingSsh,
        command: panelRepairCommand(server),
      ));
    });

    test('sends a direct server back for a new connection code', () {
      const server = PanelServer(
        id: 'd1',
        name: 'Osaka',
        url: 'https://osaka.example.com',
      );

      expect(panelRepairHint(l, server), (
        text: l.panelNeedsPairingDirect,
        command: null,
      ));
    });
  });
}
