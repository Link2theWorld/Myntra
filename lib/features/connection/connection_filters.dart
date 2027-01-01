import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';

enum ConnectionStatus { all, active, failed }

extension ConnectionStatusExt on ConnectionStatus {
  bool holds(TrackerInfo trackerInfo) => switch (this) {
    ConnectionStatus.all => true,
    ConnectionStatus.active => trackerInfo.isActive,
    ConnectionStatus.failed => trackerInfo.failure != null,
  };

  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ConnectionStatus.all => appLocalizations.connectionsAll,
      ConnectionStatus.active => appLocalizations.connectionsActive,
      ConnectionStatus.failed => appLocalizations.connectionsFailed,
    };
  }

  String emptyLabel(AppLocalizations appLocalizations) => switch (this) {
    ConnectionStatus.all => appLocalizations.nullTip(
      appLocalizations.connections,
    ),
    ConnectionStatus.active => appLocalizations.noActiveConnections,
    ConnectionStatus.failed => appLocalizations.noFailedConnections,
  };
}
