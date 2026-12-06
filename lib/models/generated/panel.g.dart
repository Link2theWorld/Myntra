// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../panel.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_PanelServer _$PanelServerFromJson(Map<String, dynamic> json) => _PanelServer(
  id: json['id'] as String,
  name: json['name'] as String,
  transport:
      $enumDecodeNullable(_$PanelTransportEnumMap, json['transport']) ??
      PanelTransport.direct,
  url: json['url'] as String? ?? '',
  fingerprint: json['fingerprint'] as String? ?? '',
  sshHost: json['sshHost'] as String? ?? '',
  sshPort: (json['sshPort'] as num?)?.toInt() ?? 22,
  sshUser: json['sshUser'] as String? ?? '',
  sshHostKey: json['sshHostKey'] as String? ?? '',
  panelAddress: json['panelAddress'] as String? ?? '',
  visitorProfiles:
      (json['visitorProfiles'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(int.parse(k), (e as num).toInt()),
      ) ??
      const {},
);

Map<String, dynamic> _$PanelServerToJson(_PanelServer instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'transport': _$PanelTransportEnumMap[instance.transport]!,
      'url': instance.url,
      'fingerprint': instance.fingerprint,
      'sshHost': instance.sshHost,
      'sshPort': instance.sshPort,
      'sshUser': instance.sshUser,
      'sshHostKey': instance.sshHostKey,
      'panelAddress': instance.panelAddress,
      'visitorProfiles': instance.visitorProfiles.map(
        (k, e) => MapEntry(k.toString(), e),
      ),
    };

const _$PanelTransportEnumMap = {
  PanelTransport.direct: 'direct',
  PanelTransport.ssh: 'ssh',
};

_PanelSettings _$PanelSettingsFromJson(Map<String, dynamic> json) =>
    _PanelSettings(
      subscriptionBaseUrl: json['subscriptionBaseUrl'] as String? ?? '',
    );

Map<String, dynamic> _$PanelSettingsToJson(_PanelSettings instance) =>
    <String, dynamic>{'subscriptionBaseUrl': instance.subscriptionBaseUrl};

_PanelStatus _$PanelStatusFromJson(Map<String, dynamic> json) => _PanelStatus(
  lineCount: (json['lineCount'] as num).toInt(),
  clientCount: (json['clientCount'] as num).toInt(),
  activeClientCount: (json['activeClientCount'] as num).toInt(),
  totalUp: (json['totalUp'] as num).toInt(),
  totalDown: (json['totalDown'] as num).toInt(),
);

Map<String, dynamic> _$PanelStatusToJson(_PanelStatus instance) =>
    <String, dynamic>{
      'lineCount': instance.lineCount,
      'clientCount': instance.clientCount,
      'activeClientCount': instance.activeClientCount,
      'totalUp': instance.totalUp,
      'totalDown': instance.totalDown,
    };

_PanelEngine _$PanelEngineFromJson(Map<String, dynamic> json) => _PanelEngine(
  running: json['running'] as bool? ?? false,
  binaryFound: json['binaryFound'] as bool? ?? false,
  version: json['version'] as String? ?? '',
  restarts: (json['restarts'] as num?)?.toInt() ?? 0,
  startedAt: json['startedAt'] == null
      ? null
      : DateTime.parse(json['startedAt'] as String),
);

Map<String, dynamic> _$PanelEngineToJson(_PanelEngine instance) =>
    <String, dynamic>{
      'running': instance.running,
      'binaryFound': instance.binaryFound,
      'version': instance.version,
      'restarts': instance.restarts,
      'startedAt': instance.startedAt?.toIso8601String(),
    };

_PanelLine _$PanelLineFromJson(Map<String, dynamic> json) => _PanelLine(
  id: (json['id'] as num).toInt(),
  name: json['name'] as String? ?? '',
  protocol: json['protocol'] as String? ?? '',
  port: (json['port'] as num?)?.toInt() ?? 0,
  enabled: json['enabled'] as bool? ?? true,
);

Map<String, dynamic> _$PanelLineToJson(_PanelLine instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'protocol': instance.protocol,
      'port': instance.port,
      'enabled': instance.enabled,
    };

_PanelVisitor _$PanelVisitorFromJson(Map<String, dynamic> json) =>
    _PanelVisitor(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? '',
      disabled: json['disabled'] as String? ?? '',
      quotaBytes: (json['quotaBytes'] as num?)?.toInt() ?? 0,
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
      usedUp: (json['usedUp'] as num?)?.toInt() ?? 0,
      usedDown: (json['usedDown'] as num?)?.toInt() ?? 0,
    );

Map<String, dynamic> _$PanelVisitorToJson(_PanelVisitor instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'disabled': instance.disabled,
      'quotaBytes': instance.quotaBytes,
      'expiresAt': instance.expiresAt?.toIso8601String(),
      'usedUp': instance.usedUp,
      'usedDown': instance.usedDown,
    };
