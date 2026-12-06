// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of '../panel.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$PanelServer {

 String get id; String get name; PanelTransport get transport; String get url; String get fingerprint; String get sshHost; int get sshPort; String get sshUser; String get sshHostKey; String get panelAddress; Map<int, int> get visitorProfiles;
/// Create a copy of PanelServer
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelServerCopyWith<PanelServer> get copyWith => _$PanelServerCopyWithImpl<PanelServer>(this as PanelServer, _$identity);

  /// Serializes this PanelServer to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelServer;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelServer&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.transport, _this.transport) || other.transport == _this.transport)&&(identical(other.url, _this.url) || other.url == _this.url)&&(identical(other.fingerprint, _this.fingerprint) || other.fingerprint == _this.fingerprint)&&(identical(other.sshHost, _this.sshHost) || other.sshHost == _this.sshHost)&&(identical(other.sshPort, _this.sshPort) || other.sshPort == _this.sshPort)&&(identical(other.sshUser, _this.sshUser) || other.sshUser == _this.sshUser)&&(identical(other.sshHostKey, _this.sshHostKey) || other.sshHostKey == _this.sshHostKey)&&(identical(other.panelAddress, _this.panelAddress) || other.panelAddress == _this.panelAddress)&&const DeepCollectionEquality().equals(other.visitorProfiles, _this.visitorProfiles));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelServer;
  return Object.hash(runtimeType,_this.id,_this.name,_this.transport,_this.url,_this.fingerprint,_this.sshHost,_this.sshPort,_this.sshUser,_this.sshHostKey,_this.panelAddress,const DeepCollectionEquality().hash(_this.visitorProfiles));
}

@override
String toString() {
  final _this = this as PanelServer;
  return 'PanelServer(id: ${_this.id}, name: ${_this.name}, transport: ${_this.transport}, url: ${_this.url}, fingerprint: ${_this.fingerprint}, sshHost: ${_this.sshHost}, sshPort: ${_this.sshPort}, sshUser: ${_this.sshUser}, sshHostKey: ${_this.sshHostKey}, panelAddress: ${_this.panelAddress}, visitorProfiles: ${_this.visitorProfiles})';
}


}

/// @nodoc
abstract mixin class $PanelServerCopyWith<$Res>  {
  factory $PanelServerCopyWith(PanelServer value, $Res Function(PanelServer) _then) = _$PanelServerCopyWithImpl;
@useResult
$Res call({
 String id, String name, PanelTransport transport, String url, String fingerprint, String sshHost, int sshPort, String sshUser, String sshHostKey, String panelAddress, Map<int, int> visitorProfiles
});




}
/// @nodoc
class _$PanelServerCopyWithImpl<$Res>
    implements $PanelServerCopyWith<$Res> {
  _$PanelServerCopyWithImpl(this._self, this._then);

  final PanelServer _self;
  final $Res Function(PanelServer) _then;

/// Create a copy of PanelServer
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? transport = null,Object? url = null,Object? fingerprint = null,Object? sshHost = null,Object? sshPort = null,Object? sshUser = null,Object? sshHostKey = null,Object? panelAddress = null,Object? visitorProfiles = null,}) {
  return _then(PanelServer(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,transport: null == transport ? _self.transport : transport // ignore: cast_nullable_to_non_nullable
as PanelTransport,url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,fingerprint: null == fingerprint ? _self.fingerprint : fingerprint // ignore: cast_nullable_to_non_nullable
as String,sshHost: null == sshHost ? _self.sshHost : sshHost // ignore: cast_nullable_to_non_nullable
as String,sshPort: null == sshPort ? _self.sshPort : sshPort // ignore: cast_nullable_to_non_nullable
as int,sshUser: null == sshUser ? _self.sshUser : sshUser // ignore: cast_nullable_to_non_nullable
as String,sshHostKey: null == sshHostKey ? _self.sshHostKey : sshHostKey // ignore: cast_nullable_to_non_nullable
as String,panelAddress: null == panelAddress ? _self.panelAddress : panelAddress // ignore: cast_nullable_to_non_nullable
as String,visitorProfiles: null == visitorProfiles ? _self.visitorProfiles : visitorProfiles // ignore: cast_nullable_to_non_nullable
as Map<int, int>,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelServer].
extension PanelServerPatterns on PanelServer {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelServer value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelServer() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelServer value)  $default,){
final _that = this;
switch (_that) {
case _PanelServer():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelServer value)?  $default,){
final _that = this;
switch (_that) {
case _PanelServer() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String name,  PanelTransport transport,  String url,  String fingerprint,  String sshHost,  int sshPort,  String sshUser,  String sshHostKey,  String panelAddress,  Map<int, int> visitorProfiles)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelServer() when $default != null:
return $default(_that.id,_that.name,_that.transport,_that.url,_that.fingerprint,_that.sshHost,_that.sshPort,_that.sshUser,_that.sshHostKey,_that.panelAddress,_that.visitorProfiles);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String name,  PanelTransport transport,  String url,  String fingerprint,  String sshHost,  int sshPort,  String sshUser,  String sshHostKey,  String panelAddress,  Map<int, int> visitorProfiles)  $default,) {final _that = this;
switch (_that) {
case _PanelServer():
return $default(_that.id,_that.name,_that.transport,_that.url,_that.fingerprint,_that.sshHost,_that.sshPort,_that.sshUser,_that.sshHostKey,_that.panelAddress,_that.visitorProfiles);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String name,  PanelTransport transport,  String url,  String fingerprint,  String sshHost,  int sshPort,  String sshUser,  String sshHostKey,  String panelAddress,  Map<int, int> visitorProfiles)?  $default,) {final _that = this;
switch (_that) {
case _PanelServer() when $default != null:
return $default(_that.id,_that.name,_that.transport,_that.url,_that.fingerprint,_that.sshHost,_that.sshPort,_that.sshUser,_that.sshHostKey,_that.panelAddress,_that.visitorProfiles);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelServer implements PanelServer {
  const _PanelServer({required this.id, required this.name, this.transport = PanelTransport.direct, this.url = '', this.fingerprint = '', this.sshHost = '', this.sshPort = 22, this.sshUser = '', this.sshHostKey = '', this.panelAddress = '',  Map<int, int> visitorProfiles = const {}}): _visitorProfiles = visitorProfiles;
  factory _PanelServer.fromJson(Map<String, dynamic> json) => _$PanelServerFromJson(json);

@override final  String id;
@override final  String name;
@override@JsonKey() final  PanelTransport transport;
@override@JsonKey() final  String url;
@override@JsonKey() final  String fingerprint;
@override@JsonKey() final  String sshHost;
@override@JsonKey() final  int sshPort;
@override@JsonKey() final  String sshUser;
@override@JsonKey() final  String sshHostKey;
@override@JsonKey() final  String panelAddress;
 final  Map<int, int> _visitorProfiles;
@override@JsonKey() Map<int, int> get visitorProfiles {
  if (_visitorProfiles is EqualUnmodifiableMapView) return _visitorProfiles;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_visitorProfiles);
}


/// Create a copy of PanelServer
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelServerCopyWith<_PanelServer> get copyWith => __$PanelServerCopyWithImpl<_PanelServer>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelServerToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelServer&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.transport, transport) || other.transport == transport)&&(identical(other.url, url) || other.url == url)&&(identical(other.fingerprint, fingerprint) || other.fingerprint == fingerprint)&&(identical(other.sshHost, sshHost) || other.sshHost == sshHost)&&(identical(other.sshPort, sshPort) || other.sshPort == sshPort)&&(identical(other.sshUser, sshUser) || other.sshUser == sshUser)&&(identical(other.sshHostKey, sshHostKey) || other.sshHostKey == sshHostKey)&&(identical(other.panelAddress, panelAddress) || other.panelAddress == panelAddress)&&const DeepCollectionEquality().equals(other.visitorProfiles, _visitorProfiles));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,name,transport,url,fingerprint,sshHost,sshPort,sshUser,sshHostKey,panelAddress,const DeepCollectionEquality().hash(_visitorProfiles));
}

@override
String toString() {
    return 'PanelServer(id: $id, name: $name, transport: $transport, url: $url, fingerprint: $fingerprint, sshHost: $sshHost, sshPort: $sshPort, sshUser: $sshUser, sshHostKey: $sshHostKey, panelAddress: $panelAddress, visitorProfiles: $visitorProfiles)';
}


}

/// @nodoc
abstract mixin class _$PanelServerCopyWith<$Res> implements $PanelServerCopyWith<$Res> {
  factory _$PanelServerCopyWith(_PanelServer value, $Res Function(_PanelServer) _then) = __$PanelServerCopyWithImpl;
@override @useResult
$Res call({
 String id, String name, PanelTransport transport, String url, String fingerprint, String sshHost, int sshPort, String sshUser, String sshHostKey, String panelAddress, Map<int, int> visitorProfiles
});




}
/// @nodoc
class __$PanelServerCopyWithImpl<$Res>
    implements _$PanelServerCopyWith<$Res> {
  __$PanelServerCopyWithImpl(this._self, this._then);

  final _PanelServer _self;
  final $Res Function(_PanelServer) _then;

/// Create a copy of PanelServer
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? transport = null,Object? url = null,Object? fingerprint = null,Object? sshHost = null,Object? sshPort = null,Object? sshUser = null,Object? sshHostKey = null,Object? panelAddress = null,Object? visitorProfiles = null,}) {
  return _then(_PanelServer(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,transport: null == transport ? _self.transport : transport // ignore: cast_nullable_to_non_nullable
as PanelTransport,url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,fingerprint: null == fingerprint ? _self.fingerprint : fingerprint // ignore: cast_nullable_to_non_nullable
as String,sshHost: null == sshHost ? _self.sshHost : sshHost // ignore: cast_nullable_to_non_nullable
as String,sshPort: null == sshPort ? _self.sshPort : sshPort // ignore: cast_nullable_to_non_nullable
as int,sshUser: null == sshUser ? _self.sshUser : sshUser // ignore: cast_nullable_to_non_nullable
as String,sshHostKey: null == sshHostKey ? _self.sshHostKey : sshHostKey // ignore: cast_nullable_to_non_nullable
as String,panelAddress: null == panelAddress ? _self.panelAddress : panelAddress // ignore: cast_nullable_to_non_nullable
as String,visitorProfiles: null == visitorProfiles ? _self._visitorProfiles : visitorProfiles // ignore: cast_nullable_to_non_nullable
as Map<int, int>,
  ));
}


}


/// @nodoc
mixin _$PanelSettings {

 String get subscriptionBaseUrl;
/// Create a copy of PanelSettings
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelSettingsCopyWith<PanelSettings> get copyWith => _$PanelSettingsCopyWithImpl<PanelSettings>(this as PanelSettings, _$identity);

  /// Serializes this PanelSettings to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelSettings;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelSettings&&(identical(other.subscriptionBaseUrl, _this.subscriptionBaseUrl) || other.subscriptionBaseUrl == _this.subscriptionBaseUrl));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelSettings;
  return Object.hash(runtimeType,_this.subscriptionBaseUrl);
}

@override
String toString() {
  final _this = this as PanelSettings;
  return 'PanelSettings(subscriptionBaseUrl: ${_this.subscriptionBaseUrl})';
}


}

/// @nodoc
abstract mixin class $PanelSettingsCopyWith<$Res>  {
  factory $PanelSettingsCopyWith(PanelSettings value, $Res Function(PanelSettings) _then) = _$PanelSettingsCopyWithImpl;
@useResult
$Res call({
 String subscriptionBaseUrl
});




}
/// @nodoc
class _$PanelSettingsCopyWithImpl<$Res>
    implements $PanelSettingsCopyWith<$Res> {
  _$PanelSettingsCopyWithImpl(this._self, this._then);

  final PanelSettings _self;
  final $Res Function(PanelSettings) _then;

/// Create a copy of PanelSettings
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? subscriptionBaseUrl = null,}) {
  return _then(PanelSettings(
subscriptionBaseUrl: null == subscriptionBaseUrl ? _self.subscriptionBaseUrl : subscriptionBaseUrl // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelSettings].
extension PanelSettingsPatterns on PanelSettings {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelSettings value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelSettings() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelSettings value)  $default,){
final _that = this;
switch (_that) {
case _PanelSettings():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelSettings value)?  $default,){
final _that = this;
switch (_that) {
case _PanelSettings() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String subscriptionBaseUrl)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelSettings() when $default != null:
return $default(_that.subscriptionBaseUrl);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String subscriptionBaseUrl)  $default,) {final _that = this;
switch (_that) {
case _PanelSettings():
return $default(_that.subscriptionBaseUrl);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String subscriptionBaseUrl)?  $default,) {final _that = this;
switch (_that) {
case _PanelSettings() when $default != null:
return $default(_that.subscriptionBaseUrl);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelSettings implements PanelSettings {
  const _PanelSettings({this.subscriptionBaseUrl = ''});
  factory _PanelSettings.fromJson(Map<String, dynamic> json) => _$PanelSettingsFromJson(json);

@override@JsonKey() final  String subscriptionBaseUrl;

/// Create a copy of PanelSettings
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelSettingsCopyWith<_PanelSettings> get copyWith => __$PanelSettingsCopyWithImpl<_PanelSettings>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelSettingsToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelSettings&&(identical(other.subscriptionBaseUrl, subscriptionBaseUrl) || other.subscriptionBaseUrl == subscriptionBaseUrl));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,subscriptionBaseUrl);
}

@override
String toString() {
    return 'PanelSettings(subscriptionBaseUrl: $subscriptionBaseUrl)';
}


}

/// @nodoc
abstract mixin class _$PanelSettingsCopyWith<$Res> implements $PanelSettingsCopyWith<$Res> {
  factory _$PanelSettingsCopyWith(_PanelSettings value, $Res Function(_PanelSettings) _then) = __$PanelSettingsCopyWithImpl;
@override @useResult
$Res call({
 String subscriptionBaseUrl
});




}
/// @nodoc
class __$PanelSettingsCopyWithImpl<$Res>
    implements _$PanelSettingsCopyWith<$Res> {
  __$PanelSettingsCopyWithImpl(this._self, this._then);

  final _PanelSettings _self;
  final $Res Function(_PanelSettings) _then;

/// Create a copy of PanelSettings
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? subscriptionBaseUrl = null,}) {
  return _then(_PanelSettings(
subscriptionBaseUrl: null == subscriptionBaseUrl ? _self.subscriptionBaseUrl : subscriptionBaseUrl // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}


/// @nodoc
mixin _$PanelStatus {

 int get lineCount; int get clientCount; int get activeClientCount; int get totalUp; int get totalDown;
/// Create a copy of PanelStatus
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelStatusCopyWith<PanelStatus> get copyWith => _$PanelStatusCopyWithImpl<PanelStatus>(this as PanelStatus, _$identity);

  /// Serializes this PanelStatus to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelStatus;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelStatus&&(identical(other.lineCount, _this.lineCount) || other.lineCount == _this.lineCount)&&(identical(other.clientCount, _this.clientCount) || other.clientCount == _this.clientCount)&&(identical(other.activeClientCount, _this.activeClientCount) || other.activeClientCount == _this.activeClientCount)&&(identical(other.totalUp, _this.totalUp) || other.totalUp == _this.totalUp)&&(identical(other.totalDown, _this.totalDown) || other.totalDown == _this.totalDown));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelStatus;
  return Object.hash(runtimeType,_this.lineCount,_this.clientCount,_this.activeClientCount,_this.totalUp,_this.totalDown);
}

@override
String toString() {
  final _this = this as PanelStatus;
  return 'PanelStatus(lineCount: ${_this.lineCount}, clientCount: ${_this.clientCount}, activeClientCount: ${_this.activeClientCount}, totalUp: ${_this.totalUp}, totalDown: ${_this.totalDown})';
}


}

/// @nodoc
abstract mixin class $PanelStatusCopyWith<$Res>  {
  factory $PanelStatusCopyWith(PanelStatus value, $Res Function(PanelStatus) _then) = _$PanelStatusCopyWithImpl;
@useResult
$Res call({
 int lineCount, int clientCount, int activeClientCount, int totalUp, int totalDown
});




}
/// @nodoc
class _$PanelStatusCopyWithImpl<$Res>
    implements $PanelStatusCopyWith<$Res> {
  _$PanelStatusCopyWithImpl(this._self, this._then);

  final PanelStatus _self;
  final $Res Function(PanelStatus) _then;

/// Create a copy of PanelStatus
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? lineCount = null,Object? clientCount = null,Object? activeClientCount = null,Object? totalUp = null,Object? totalDown = null,}) {
  return _then(PanelStatus(
lineCount: null == lineCount ? _self.lineCount : lineCount // ignore: cast_nullable_to_non_nullable
as int,clientCount: null == clientCount ? _self.clientCount : clientCount // ignore: cast_nullable_to_non_nullable
as int,activeClientCount: null == activeClientCount ? _self.activeClientCount : activeClientCount // ignore: cast_nullable_to_non_nullable
as int,totalUp: null == totalUp ? _self.totalUp : totalUp // ignore: cast_nullable_to_non_nullable
as int,totalDown: null == totalDown ? _self.totalDown : totalDown // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelStatus].
extension PanelStatusPatterns on PanelStatus {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelStatus value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelStatus() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelStatus value)  $default,){
final _that = this;
switch (_that) {
case _PanelStatus():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelStatus value)?  $default,){
final _that = this;
switch (_that) {
case _PanelStatus() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int lineCount,  int clientCount,  int activeClientCount,  int totalUp,  int totalDown)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelStatus() when $default != null:
return $default(_that.lineCount,_that.clientCount,_that.activeClientCount,_that.totalUp,_that.totalDown);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int lineCount,  int clientCount,  int activeClientCount,  int totalUp,  int totalDown)  $default,) {final _that = this;
switch (_that) {
case _PanelStatus():
return $default(_that.lineCount,_that.clientCount,_that.activeClientCount,_that.totalUp,_that.totalDown);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int lineCount,  int clientCount,  int activeClientCount,  int totalUp,  int totalDown)?  $default,) {final _that = this;
switch (_that) {
case _PanelStatus() when $default != null:
return $default(_that.lineCount,_that.clientCount,_that.activeClientCount,_that.totalUp,_that.totalDown);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelStatus implements PanelStatus {
  const _PanelStatus({required this.lineCount, required this.clientCount, required this.activeClientCount, required this.totalUp, required this.totalDown});
  factory _PanelStatus.fromJson(Map<String, dynamic> json) => _$PanelStatusFromJson(json);

@override final  int lineCount;
@override final  int clientCount;
@override final  int activeClientCount;
@override final  int totalUp;
@override final  int totalDown;

/// Create a copy of PanelStatus
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelStatusCopyWith<_PanelStatus> get copyWith => __$PanelStatusCopyWithImpl<_PanelStatus>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelStatusToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelStatus&&(identical(other.lineCount, lineCount) || other.lineCount == lineCount)&&(identical(other.clientCount, clientCount) || other.clientCount == clientCount)&&(identical(other.activeClientCount, activeClientCount) || other.activeClientCount == activeClientCount)&&(identical(other.totalUp, totalUp) || other.totalUp == totalUp)&&(identical(other.totalDown, totalDown) || other.totalDown == totalDown));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,lineCount,clientCount,activeClientCount,totalUp,totalDown);
}

@override
String toString() {
    return 'PanelStatus(lineCount: $lineCount, clientCount: $clientCount, activeClientCount: $activeClientCount, totalUp: $totalUp, totalDown: $totalDown)';
}


}

/// @nodoc
abstract mixin class _$PanelStatusCopyWith<$Res> implements $PanelStatusCopyWith<$Res> {
  factory _$PanelStatusCopyWith(_PanelStatus value, $Res Function(_PanelStatus) _then) = __$PanelStatusCopyWithImpl;
@override @useResult
$Res call({
 int lineCount, int clientCount, int activeClientCount, int totalUp, int totalDown
});




}
/// @nodoc
class __$PanelStatusCopyWithImpl<$Res>
    implements _$PanelStatusCopyWith<$Res> {
  __$PanelStatusCopyWithImpl(this._self, this._then);

  final _PanelStatus _self;
  final $Res Function(_PanelStatus) _then;

/// Create a copy of PanelStatus
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? lineCount = null,Object? clientCount = null,Object? activeClientCount = null,Object? totalUp = null,Object? totalDown = null,}) {
  return _then(_PanelStatus(
lineCount: null == lineCount ? _self.lineCount : lineCount // ignore: cast_nullable_to_non_nullable
as int,clientCount: null == clientCount ? _self.clientCount : clientCount // ignore: cast_nullable_to_non_nullable
as int,activeClientCount: null == activeClientCount ? _self.activeClientCount : activeClientCount // ignore: cast_nullable_to_non_nullable
as int,totalUp: null == totalUp ? _self.totalUp : totalUp // ignore: cast_nullable_to_non_nullable
as int,totalDown: null == totalDown ? _self.totalDown : totalDown // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}


/// @nodoc
mixin _$PanelEngine {

 bool get running; bool get binaryFound; String get version; int get restarts; DateTime? get startedAt;
/// Create a copy of PanelEngine
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelEngineCopyWith<PanelEngine> get copyWith => _$PanelEngineCopyWithImpl<PanelEngine>(this as PanelEngine, _$identity);

  /// Serializes this PanelEngine to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelEngine;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelEngine&&(identical(other.running, _this.running) || other.running == _this.running)&&(identical(other.binaryFound, _this.binaryFound) || other.binaryFound == _this.binaryFound)&&(identical(other.version, _this.version) || other.version == _this.version)&&(identical(other.restarts, _this.restarts) || other.restarts == _this.restarts)&&(identical(other.startedAt, _this.startedAt) || other.startedAt == _this.startedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelEngine;
  return Object.hash(runtimeType,_this.running,_this.binaryFound,_this.version,_this.restarts,_this.startedAt);
}

@override
String toString() {
  final _this = this as PanelEngine;
  return 'PanelEngine(running: ${_this.running}, binaryFound: ${_this.binaryFound}, version: ${_this.version}, restarts: ${_this.restarts}, startedAt: ${_this.startedAt})';
}


}

/// @nodoc
abstract mixin class $PanelEngineCopyWith<$Res>  {
  factory $PanelEngineCopyWith(PanelEngine value, $Res Function(PanelEngine) _then) = _$PanelEngineCopyWithImpl;
@useResult
$Res call({
 bool running, bool binaryFound, String version, int restarts, DateTime? startedAt
});




}
/// @nodoc
class _$PanelEngineCopyWithImpl<$Res>
    implements $PanelEngineCopyWith<$Res> {
  _$PanelEngineCopyWithImpl(this._self, this._then);

  final PanelEngine _self;
  final $Res Function(PanelEngine) _then;

/// Create a copy of PanelEngine
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? running = null,Object? binaryFound = null,Object? version = null,Object? restarts = null,Object? startedAt = freezed,}) {
  return _then(PanelEngine(
running: null == running ? _self.running : running // ignore: cast_nullable_to_non_nullable
as bool,binaryFound: null == binaryFound ? _self.binaryFound : binaryFound // ignore: cast_nullable_to_non_nullable
as bool,version: null == version ? _self.version : version // ignore: cast_nullable_to_non_nullable
as String,restarts: null == restarts ? _self.restarts : restarts // ignore: cast_nullable_to_non_nullable
as int,startedAt: freezed == startedAt ? _self.startedAt : startedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelEngine].
extension PanelEnginePatterns on PanelEngine {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelEngine value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelEngine() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelEngine value)  $default,){
final _that = this;
switch (_that) {
case _PanelEngine():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelEngine value)?  $default,){
final _that = this;
switch (_that) {
case _PanelEngine() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( bool running,  bool binaryFound,  String version,  int restarts,  DateTime? startedAt)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelEngine() when $default != null:
return $default(_that.running,_that.binaryFound,_that.version,_that.restarts,_that.startedAt);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( bool running,  bool binaryFound,  String version,  int restarts,  DateTime? startedAt)  $default,) {final _that = this;
switch (_that) {
case _PanelEngine():
return $default(_that.running,_that.binaryFound,_that.version,_that.restarts,_that.startedAt);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( bool running,  bool binaryFound,  String version,  int restarts,  DateTime? startedAt)?  $default,) {final _that = this;
switch (_that) {
case _PanelEngine() when $default != null:
return $default(_that.running,_that.binaryFound,_that.version,_that.restarts,_that.startedAt);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelEngine implements PanelEngine {
  const _PanelEngine({this.running = false, this.binaryFound = false, this.version = '', this.restarts = 0, this.startedAt});
  factory _PanelEngine.fromJson(Map<String, dynamic> json) => _$PanelEngineFromJson(json);

@override@JsonKey() final  bool running;
@override@JsonKey() final  bool binaryFound;
@override@JsonKey() final  String version;
@override@JsonKey() final  int restarts;
@override final  DateTime? startedAt;

/// Create a copy of PanelEngine
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelEngineCopyWith<_PanelEngine> get copyWith => __$PanelEngineCopyWithImpl<_PanelEngine>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelEngineToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelEngine&&(identical(other.running, running) || other.running == running)&&(identical(other.binaryFound, binaryFound) || other.binaryFound == binaryFound)&&(identical(other.version, version) || other.version == version)&&(identical(other.restarts, restarts) || other.restarts == restarts)&&(identical(other.startedAt, startedAt) || other.startedAt == startedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,running,binaryFound,version,restarts,startedAt);
}

@override
String toString() {
    return 'PanelEngine(running: $running, binaryFound: $binaryFound, version: $version, restarts: $restarts, startedAt: $startedAt)';
}


}

/// @nodoc
abstract mixin class _$PanelEngineCopyWith<$Res> implements $PanelEngineCopyWith<$Res> {
  factory _$PanelEngineCopyWith(_PanelEngine value, $Res Function(_PanelEngine) _then) = __$PanelEngineCopyWithImpl;
@override @useResult
$Res call({
 bool running, bool binaryFound, String version, int restarts, DateTime? startedAt
});




}
/// @nodoc
class __$PanelEngineCopyWithImpl<$Res>
    implements _$PanelEngineCopyWith<$Res> {
  __$PanelEngineCopyWithImpl(this._self, this._then);

  final _PanelEngine _self;
  final $Res Function(_PanelEngine) _then;

/// Create a copy of PanelEngine
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? running = null,Object? binaryFound = null,Object? version = null,Object? restarts = null,Object? startedAt = freezed,}) {
  return _then(_PanelEngine(
running: null == running ? _self.running : running // ignore: cast_nullable_to_non_nullable
as bool,binaryFound: null == binaryFound ? _self.binaryFound : binaryFound // ignore: cast_nullable_to_non_nullable
as bool,version: null == version ? _self.version : version // ignore: cast_nullable_to_non_nullable
as String,restarts: null == restarts ? _self.restarts : restarts // ignore: cast_nullable_to_non_nullable
as int,startedAt: freezed == startedAt ? _self.startedAt : startedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}


}


/// @nodoc
mixin _$PanelLine {

 int get id; String get name; String get protocol; int get port; bool get enabled;
/// Create a copy of PanelLine
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelLineCopyWith<PanelLine> get copyWith => _$PanelLineCopyWithImpl<PanelLine>(this as PanelLine, _$identity);

  /// Serializes this PanelLine to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelLine;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelLine&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.protocol, _this.protocol) || other.protocol == _this.protocol)&&(identical(other.port, _this.port) || other.port == _this.port)&&(identical(other.enabled, _this.enabled) || other.enabled == _this.enabled));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelLine;
  return Object.hash(runtimeType,_this.id,_this.name,_this.protocol,_this.port,_this.enabled);
}

@override
String toString() {
  final _this = this as PanelLine;
  return 'PanelLine(id: ${_this.id}, name: ${_this.name}, protocol: ${_this.protocol}, port: ${_this.port}, enabled: ${_this.enabled})';
}


}

/// @nodoc
abstract mixin class $PanelLineCopyWith<$Res>  {
  factory $PanelLineCopyWith(PanelLine value, $Res Function(PanelLine) _then) = _$PanelLineCopyWithImpl;
@useResult
$Res call({
 int id, String name, String protocol, int port, bool enabled
});




}
/// @nodoc
class _$PanelLineCopyWithImpl<$Res>
    implements $PanelLineCopyWith<$Res> {
  _$PanelLineCopyWithImpl(this._self, this._then);

  final PanelLine _self;
  final $Res Function(PanelLine) _then;

/// Create a copy of PanelLine
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? protocol = null,Object? port = null,Object? enabled = null,}) {
  return _then(PanelLine(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,protocol: null == protocol ? _self.protocol : protocol // ignore: cast_nullable_to_non_nullable
as String,port: null == port ? _self.port : port // ignore: cast_nullable_to_non_nullable
as int,enabled: null == enabled ? _self.enabled : enabled // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelLine].
extension PanelLinePatterns on PanelLine {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelLine value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelLine() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelLine value)  $default,){
final _that = this;
switch (_that) {
case _PanelLine():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelLine value)?  $default,){
final _that = this;
switch (_that) {
case _PanelLine() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int id,  String name,  String protocol,  int port,  bool enabled)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelLine() when $default != null:
return $default(_that.id,_that.name,_that.protocol,_that.port,_that.enabled);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int id,  String name,  String protocol,  int port,  bool enabled)  $default,) {final _that = this;
switch (_that) {
case _PanelLine():
return $default(_that.id,_that.name,_that.protocol,_that.port,_that.enabled);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int id,  String name,  String protocol,  int port,  bool enabled)?  $default,) {final _that = this;
switch (_that) {
case _PanelLine() when $default != null:
return $default(_that.id,_that.name,_that.protocol,_that.port,_that.enabled);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelLine implements PanelLine {
  const _PanelLine({required this.id, this.name = '', this.protocol = '', this.port = 0, this.enabled = true});
  factory _PanelLine.fromJson(Map<String, dynamic> json) => _$PanelLineFromJson(json);

@override final  int id;
@override@JsonKey() final  String name;
@override@JsonKey() final  String protocol;
@override@JsonKey() final  int port;
@override@JsonKey() final  bool enabled;

/// Create a copy of PanelLine
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelLineCopyWith<_PanelLine> get copyWith => __$PanelLineCopyWithImpl<_PanelLine>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelLineToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelLine&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.protocol, protocol) || other.protocol == protocol)&&(identical(other.port, port) || other.port == port)&&(identical(other.enabled, enabled) || other.enabled == enabled));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,name,protocol,port,enabled);
}

@override
String toString() {
    return 'PanelLine(id: $id, name: $name, protocol: $protocol, port: $port, enabled: $enabled)';
}


}

/// @nodoc
abstract mixin class _$PanelLineCopyWith<$Res> implements $PanelLineCopyWith<$Res> {
  factory _$PanelLineCopyWith(_PanelLine value, $Res Function(_PanelLine) _then) = __$PanelLineCopyWithImpl;
@override @useResult
$Res call({
 int id, String name, String protocol, int port, bool enabled
});




}
/// @nodoc
class __$PanelLineCopyWithImpl<$Res>
    implements _$PanelLineCopyWith<$Res> {
  __$PanelLineCopyWithImpl(this._self, this._then);

  final _PanelLine _self;
  final $Res Function(_PanelLine) _then;

/// Create a copy of PanelLine
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? protocol = null,Object? port = null,Object? enabled = null,}) {
  return _then(_PanelLine(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,protocol: null == protocol ? _self.protocol : protocol // ignore: cast_nullable_to_non_nullable
as String,port: null == port ? _self.port : port // ignore: cast_nullable_to_non_nullable
as int,enabled: null == enabled ? _self.enabled : enabled // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}


/// @nodoc
mixin _$PanelVisitor {

 int get id; String get name; String get disabled; int get quotaBytes; DateTime? get expiresAt; int get usedUp; int get usedDown;
/// Create a copy of PanelVisitor
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PanelVisitorCopyWith<PanelVisitor> get copyWith => _$PanelVisitorCopyWithImpl<PanelVisitor>(this as PanelVisitor, _$identity);

  /// Serializes this PanelVisitor to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as PanelVisitor;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PanelVisitor&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.disabled, _this.disabled) || other.disabled == _this.disabled)&&(identical(other.quotaBytes, _this.quotaBytes) || other.quotaBytes == _this.quotaBytes)&&(identical(other.expiresAt, _this.expiresAt) || other.expiresAt == _this.expiresAt)&&(identical(other.usedUp, _this.usedUp) || other.usedUp == _this.usedUp)&&(identical(other.usedDown, _this.usedDown) || other.usedDown == _this.usedDown));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as PanelVisitor;
  return Object.hash(runtimeType,_this.id,_this.name,_this.disabled,_this.quotaBytes,_this.expiresAt,_this.usedUp,_this.usedDown);
}

@override
String toString() {
  final _this = this as PanelVisitor;
  return 'PanelVisitor(id: ${_this.id}, name: ${_this.name}, disabled: ${_this.disabled}, quotaBytes: ${_this.quotaBytes}, expiresAt: ${_this.expiresAt}, usedUp: ${_this.usedUp}, usedDown: ${_this.usedDown})';
}


}

/// @nodoc
abstract mixin class $PanelVisitorCopyWith<$Res>  {
  factory $PanelVisitorCopyWith(PanelVisitor value, $Res Function(PanelVisitor) _then) = _$PanelVisitorCopyWithImpl;
@useResult
$Res call({
 int id, String name, String disabled, int quotaBytes, DateTime? expiresAt, int usedUp, int usedDown
});




}
/// @nodoc
class _$PanelVisitorCopyWithImpl<$Res>
    implements $PanelVisitorCopyWith<$Res> {
  _$PanelVisitorCopyWithImpl(this._self, this._then);

  final PanelVisitor _self;
  final $Res Function(PanelVisitor) _then;

/// Create a copy of PanelVisitor
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? disabled = null,Object? quotaBytes = null,Object? expiresAt = freezed,Object? usedUp = null,Object? usedDown = null,}) {
  return _then(PanelVisitor(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,disabled: null == disabled ? _self.disabled : disabled // ignore: cast_nullable_to_non_nullable
as String,quotaBytes: null == quotaBytes ? _self.quotaBytes : quotaBytes // ignore: cast_nullable_to_non_nullable
as int,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,usedUp: null == usedUp ? _self.usedUp : usedUp // ignore: cast_nullable_to_non_nullable
as int,usedDown: null == usedDown ? _self.usedDown : usedDown // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [PanelVisitor].
extension PanelVisitorPatterns on PanelVisitor {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PanelVisitor value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PanelVisitor() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PanelVisitor value)  $default,){
final _that = this;
switch (_that) {
case _PanelVisitor():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PanelVisitor value)?  $default,){
final _that = this;
switch (_that) {
case _PanelVisitor() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int id,  String name,  String disabled,  int quotaBytes,  DateTime? expiresAt,  int usedUp,  int usedDown)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PanelVisitor() when $default != null:
return $default(_that.id,_that.name,_that.disabled,_that.quotaBytes,_that.expiresAt,_that.usedUp,_that.usedDown);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int id,  String name,  String disabled,  int quotaBytes,  DateTime? expiresAt,  int usedUp,  int usedDown)  $default,) {final _that = this;
switch (_that) {
case _PanelVisitor():
return $default(_that.id,_that.name,_that.disabled,_that.quotaBytes,_that.expiresAt,_that.usedUp,_that.usedDown);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int id,  String name,  String disabled,  int quotaBytes,  DateTime? expiresAt,  int usedUp,  int usedDown)?  $default,) {final _that = this;
switch (_that) {
case _PanelVisitor() when $default != null:
return $default(_that.id,_that.name,_that.disabled,_that.quotaBytes,_that.expiresAt,_that.usedUp,_that.usedDown);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _PanelVisitor implements PanelVisitor {
  const _PanelVisitor({required this.id, this.name = '', this.disabled = '', this.quotaBytes = 0, this.expiresAt, this.usedUp = 0, this.usedDown = 0});
  factory _PanelVisitor.fromJson(Map<String, dynamic> json) => _$PanelVisitorFromJson(json);

@override final  int id;
@override@JsonKey() final  String name;
@override@JsonKey() final  String disabled;
@override@JsonKey() final  int quotaBytes;
@override final  DateTime? expiresAt;
@override@JsonKey() final  int usedUp;
@override@JsonKey() final  int usedDown;

/// Create a copy of PanelVisitor
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PanelVisitorCopyWith<_PanelVisitor> get copyWith => __$PanelVisitorCopyWithImpl<_PanelVisitor>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$PanelVisitorToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PanelVisitor&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.disabled, disabled) || other.disabled == disabled)&&(identical(other.quotaBytes, quotaBytes) || other.quotaBytes == quotaBytes)&&(identical(other.expiresAt, expiresAt) || other.expiresAt == expiresAt)&&(identical(other.usedUp, usedUp) || other.usedUp == usedUp)&&(identical(other.usedDown, usedDown) || other.usedDown == usedDown));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,name,disabled,quotaBytes,expiresAt,usedUp,usedDown);
}

@override
String toString() {
    return 'PanelVisitor(id: $id, name: $name, disabled: $disabled, quotaBytes: $quotaBytes, expiresAt: $expiresAt, usedUp: $usedUp, usedDown: $usedDown)';
}


}

/// @nodoc
abstract mixin class _$PanelVisitorCopyWith<$Res> implements $PanelVisitorCopyWith<$Res> {
  factory _$PanelVisitorCopyWith(_PanelVisitor value, $Res Function(_PanelVisitor) _then) = __$PanelVisitorCopyWithImpl;
@override @useResult
$Res call({
 int id, String name, String disabled, int quotaBytes, DateTime? expiresAt, int usedUp, int usedDown
});




}
/// @nodoc
class __$PanelVisitorCopyWithImpl<$Res>
    implements _$PanelVisitorCopyWith<$Res> {
  __$PanelVisitorCopyWithImpl(this._self, this._then);

  final _PanelVisitor _self;
  final $Res Function(_PanelVisitor) _then;

/// Create a copy of PanelVisitor
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? disabled = null,Object? quotaBytes = null,Object? expiresAt = freezed,Object? usedUp = null,Object? usedDown = null,}) {
  return _then(_PanelVisitor(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,disabled: null == disabled ? _self.disabled : disabled // ignore: cast_nullable_to_non_nullable
as String,quotaBytes: null == quotaBytes ? _self.quotaBytes : quotaBytes // ignore: cast_nullable_to_non_nullable
as int,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,usedUp: null == usedUp ? _self.usedUp : usedUp // ignore: cast_nullable_to_non_nullable
as int,usedDown: null == usedDown ? _self.usedDown : usedDown // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

// dart format on
