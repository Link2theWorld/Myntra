// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../panel_account.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_PanelToken _$PanelTokenFromJson(Map<String, dynamic> json) => _PanelToken(
  id: (json['id'] as num).toInt(),
  name: json['name'] as String? ?? '',
  scope: json['scope'] as String? ?? PanelTokenScope.read,
  createdAt: json['createdAt'] == null
      ? null
      : DateTime.parse(json['createdAt'] as String),
  lastUsedAt: json['lastUsedAt'] == null
      ? null
      : DateTime.parse(json['lastUsedAt'] as String),
);

Map<String, dynamic> _$PanelTokenToJson(_PanelToken instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'scope': instance.scope,
      'createdAt': instance.createdAt?.toIso8601String(),
      'lastUsedAt': instance.lastUsedAt?.toIso8601String(),
    };
