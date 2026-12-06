import 'package:freezed_annotation/freezed_annotation.dart';

part 'generated/panel.freezed.dart';
part 'generated/panel.g.dart';

enum PanelTransport { direct, ssh }

/// A Mintyx panel; its API token and SSH key live only in the system secret store.
@freezed
abstract class PanelServer with _$PanelServer {
  const factory PanelServer({
    required String id,
    required String name,
    @Default(PanelTransport.direct) PanelTransport transport,
    @Default('') String url,
    @Default('') String fingerprint,
    @Default('') String sshHost,
    @Default(22) int sshPort,
    @Default('') String sshUser,
    @Default('') String sshHostKey,
    @Default('') String panelAddress,
    @Default({}) Map<int, int> visitorProfiles,
  }) = _PanelServer;

  factory PanelServer.fromJson(Map<String, Object?> json) =>
      _$PanelServerFromJson(json);
}

extension PanelServerExt on PanelServer {
  bool get isSsh => transport == PanelTransport.ssh;

  bool get isPlainHttp =>
      !isSsh && (Uri.tryParse(url)?.isScheme('http') ?? false);

  bool get isPinned => isSsh ? sshHostKey.isNotEmpty : fingerprint.isNotEmpty;

  String get host => isSsh ? sshHost : (Uri.tryParse(url)?.host ?? url);
}

@freezed
abstract class PanelSettings with _$PanelSettings {
  const factory PanelSettings({@Default('') String subscriptionBaseUrl}) =
      _PanelSettings;

  factory PanelSettings.fromJson(Map<String, Object?> json) =>
      _$PanelSettingsFromJson(json);
}

/// Every field is required: a Mintyx panel always sends them, and pairing
/// takes them as the sign that one answered.
@freezed
abstract class PanelStatus with _$PanelStatus {
  const factory PanelStatus({
    required int lineCount,
    required int clientCount,
    required int activeClientCount,
    required int totalUp,
    required int totalDown,
  }) = _PanelStatus;

  factory PanelStatus.fromJson(Map<String, Object?> json) =>
      _$PanelStatusFromJson(json);
}

extension PanelStatusExt on PanelStatus {
  int get total => totalUp + totalDown;
}

@freezed
abstract class PanelEngine with _$PanelEngine {
  const factory PanelEngine({
    @Default(false) bool running,
    @Default(false) bool binaryFound,
    @Default('') String version,
    @Default(0) int restarts,
    DateTime? startedAt,
  }) = _PanelEngine;

  factory PanelEngine.fromJson(Map<String, Object?> json) =>
      _$PanelEngineFromJson(json);
}

@freezed
abstract class PanelLine with _$PanelLine {
  const factory PanelLine({
    required int id,
    @Default('') String name,
    @Default('') String protocol,
    @Default(0) int port,
    @Default(true) bool enabled,
  }) = _PanelLine;

  factory PanelLine.fromJson(Map<String, Object?> json) =>
      _$PanelLineFromJson(json);
}

/// A panel `client`; [disabled] is empty, `manual`, `quota` or `expired`.
@freezed
abstract class PanelVisitor with _$PanelVisitor {
  const factory PanelVisitor({
    required int id,
    @Default('') String name,
    @Default('') String disabled,
    @Default(0) int quotaBytes,
    DateTime? expiresAt,
    @Default(0) int usedUp,
    @Default(0) int usedDown,
  }) = _PanelVisitor;

  factory PanelVisitor.fromJson(Map<String, Object?> json) =>
      _$PanelVisitorFromJson(json);
}

extension PanelVisitorExt on PanelVisitor {
  bool get isEnabled => disabled.isEmpty;

  bool get canToggle => disabled.isEmpty || disabled == 'manual';

  int get used => usedUp + usedDown;
}

typedef PanelOverview = ({PanelStatus status, PanelEngine engine});
