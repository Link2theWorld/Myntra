import 'dart:async';
import 'dart:io' as io;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';

typedef DAVClientFactory = DAVClient Function(DAVProps props);

class DAVClient {
  DAVClient(this._dav, {String? root})
    : _transport = _transportTo(_dav),
      _root = root,
      fileName = _dav.fileName;

  static DAVTransport _transportTo(DAVProps dav, {bool direct = false}) =>
      DAVTransport(
        uri: dav.uri,
        user: dav.user,
        password: dav.password,
        dio: direct ? request.directDio([?dav.uri.trim().webUri]) : null,
      );

  final DAVProps _dav;
  final DAVTransport _transport;
  final String? _root;
  final String fileName;

  Future<bool> ping() async {
    try {
      await _transport.options('/');
      return true;
    } catch (e) {
      commonPrint.log(
        'dav ping error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  String get root => _root ?? davBackupRoot();

  String get backupFile => '$root/$fileName';

  /// [direct] lets this one transfer go past the tunnel while no run is up.
  Future<void> upload(String localPath, {bool direct = false}) async {
    final transport = direct ? _transportTo(_dav, direct: true) : _transport;
    await transport.mkcol(root);
    await transport.put(backupFile, await io.File(localPath).readAsBytes());
  }

  /// [direct] as for [upload].
  Future<void> download(String localPath, {bool direct = false}) async {
    final transport = direct ? _transportTo(_dav, direct: true) : _transport;
    final bytes = await transport.get(backupFile);
    await io.File(localPath).safeWriteAsBytes(bytes);
  }
}

class DAVConnectionController extends ValueNotifier<bool?> {
  DAVConnectionController({DAVClientFactory? createClient})
    : _createClient = createClient ?? DAVClient.new,
      super(null);

  final DAVClientFactory _createClient;

  DAVProps? _lastProps;
  bool _hasUpdated = false;
  int _requestId = 0;
  bool _disposed = false;

  DAVClient? client;

  Future<void> update(DAVProps? props) async {
    DAVClient? nextClient;
    try {
      nextClient = props == null ? null : _createClient(props);
    } on FormatException {
      nextClient = null;
    }
    client = nextClient;

    final rawProps = props?.copyWith(fileName: '');
    final rawLastProps = _lastProps?.copyWith(fileName: '');
    final isSameCredentials = _hasUpdated && rawProps == rawLastProps;
    _lastProps = props;
    _hasUpdated = true;
    if (isSameCredentials) {
      return;
    }

    final requestId = ++_requestId;
    value = null;
    final result = await nextClient?.ping() ?? false;
    if (!_disposed && requestId == _requestId) {
      value = result;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestId++;
    super.dispose();
  }
}
