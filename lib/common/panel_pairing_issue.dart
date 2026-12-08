import 'dart:io';

import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';

/// A refused connection or a timeout is none of these; it is unreachable.
enum PanelPairingIssue { missing, rejected, hostKeyChanged }

PanelPairingIssue? panelPairingIssueOf(Object error) => switch (error) {
  PanelTokenMissingException() => PanelPairingIssue.missing,
  PanelException(status: 401) => PanelPairingIssue.rejected,
  PanelSshException(
    issue: PanelSshIssue.authFailed || PanelSshIssue.invalidKey,
  ) =>
    PanelPairingIssue.rejected,
  PanelSshException(issue: PanelSshIssue.hostKeyMismatch) ||
  PanelCertificateException(changed: true) => PanelPairingIssue.hostKeyChanged,
  _ => null,
};

/// Pairing matches the stored host and port; -no-client spares the visitors.
String panelRepairCommand(PanelServer server, {bool? windows}) {
  final onWindows = windows ?? Platform.isWindows;
  final name = server.name.trim();
  return [
    'mintyx-deploy',
    'myntra',
    '-host',
    _quoted(server.sshHost.trim(), windows: onWindows),
    if (server.sshPort != 22) ...['-port', '${server.sshPort}'],
    if (name.isNotEmpty) ...['-name', _quoted(name, windows: onWindows)],
    '-no-client',
  ].join(' ');
}

/// What to do about a server that needs pairing again; [command] only for SSH.
typedef PanelRepairHint = ({String text, String? command});

PanelRepairHint panelRepairHint(
  AppLocalizations appLocalizations,
  PanelServer server,
) => server.isSsh
    ? (
        text: appLocalizations.panelNeedsPairingSsh,
        command: panelRepairCommand(server),
      )
    : (text: appLocalizations.panelNeedsPairingDirect, command: null);

final _plainArgument = RegExp(r'^[A-Za-z0-9@%+=:,./_-]+$');
final _powerShellQuotes = RegExp('[\'‘’‚‛]');

String _quoted(String value, {required bool windows}) {
  if (_plainArgument.hasMatch(value)) {
    return value;
  }
  final escaped = windows
      ? value.replaceAllMapped(_powerShellQuotes, (m) => '${m[0]}${m[0]}')
      : value.replaceAll("'", r"'\''");
  return "'$escaped'";
}
