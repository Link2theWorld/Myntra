import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/login_key.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_account.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/panel_sign_in.g.dart';

/// How this device signs in to a panel, and the ids of the login keys it
/// holds there.
typedef PanelSignInState = ({PanelSignInMode mode, Set<int> keyIds});

@Riverpod(keepAlive: true)
Future<PanelSignInState> panelSignIn(Ref ref, String id) async {
  final store = ref.watch(secretStoreProvider);
  final secrets = store == null
      ? null
      : PanelSecrets.decode(await store.read(id));
  return (
    mode: secrets?.signInMode ?? PanelSignInMode.password,
    keyIds: {?secrets?.loginKey?.id, ?secrets?.hardwareKey?.id},
  );
}

@Riverpod(keepAlive: true)
Future<bool> loginHardwareAvailable(Ref ref) async =>
    await ref.watch(loginKeysProvider)?.hardwareAvailable() ?? false;

/// What this device calls itself in a panel's list of login keys.
String panelLoginKeyName() {
  var host = Platform.localHostname.trim();
  if (host.endsWith('.local')) {
    host = host.substring(0, host.length - '.local'.length);
  }
  final name = host.isEmpty ? 'Myntra' : 'Myntra · $host';
  final runes = name.runes.toList();
  return runes.length <= 64 ? name : String.fromCharCodes(runes.take(64));
}

@Riverpod(keepAlive: true)
class PanelSignInActions extends _$PanelSignInActions {
  @override
  void build() {}

  SecretStore get _store =>
      ref.read(secretStoreProvider) ??
      (throw const SecretStoreException('unavailable', 0));

  LoginKeys get _keys =>
      ref.read(loginKeysProvider) ??
      (throw const LoginKeyException('failed', 'no login keys here'));

  /// Moves [server] to [mode]. The panel learns of a new key before this
  /// device relies on it, and forgets an old one only after.
  Future<void> setMode(PanelServer server, PanelSignInMode mode) async {
    final store = _store;
    final secrets =
        PanelSecrets.decode(await store.read(server.id)) ??
        (throw const PanelTokenMissingException());
    final from = secrets.signInMode;
    if (from == mode) {
      return;
    }
    final keepApi = ref.listen(panelApiProvider(server.id), (_, _) {});
    try {
      final api = await ref.read(panelApiProvider(server.id).future);
      final next = switch ((from, mode)) {
        (PanelSignInMode.password, _) => await _fromToken(
          api,
          secrets,
          hardware: mode == PanelSignInMode.hardware,
        ),
        (_, PanelSignInMode.password) => await _backToToken(api, secrets),
        (PanelSignInMode.key, PanelSignInMode.hardware) => await _addHardware(
          api,
          secrets,
        ),
        _ => await _dropHardware(api, secrets),
      };
      await store.write(server.id, next.encode());
      await _forgetOldKeys(api, secrets, mode);
    } finally {
      keepApi.close();
      ref
        ..invalidate(panelApiProvider(server.id))
        ..invalidate(panelSignInProvider(server.id));
    }
  }

  Future<PanelSecrets> _fromToken(
    PanelApi api,
    PanelSecrets secrets, {
    required bool hardware,
  }) async {
    final name = panelLoginKeyName();
    final software = await _keys.create(hardware: false);
    final hard = hardware ? await _keys.create(hardware: true) : null;
    final added = await api.exchangeToken([
      (
        name: name,
        hardware: false,
        scope: hardware ? PanelTokenScope.read : PanelTokenScope.write,
        publicKey: software.publicKey,
      ),
      if (hard != null)
        (
          name: name,
          hardware: true,
          scope: PanelTokenScope.write,
          publicKey: hard.publicKey,
        ),
    ]);
    if (added.length != (hard == null ? 1 : 2)) {
      throw const PanelException.notPanel();
    }
    return PanelSecrets(
      privateKey: secrets.privateKey,
      loginKey: _deviceKey(added.first.id, software),
      hardwareKey: hard == null ? null : _deviceKey(added.last.id, hard),
    );
  }

  Future<PanelSecrets> _addHardware(PanelApi api, PanelSecrets secrets) async {
    final session = await api.keySession();
    final hard = await _keys.create(hardware: true);
    final added = await api.addLoginKey(session, (
      name: panelLoginKeyName(),
      hardware: true,
      scope: PanelTokenScope.write,
      publicKey: hard.publicKey,
    ));
    return PanelSecrets(
      privateKey: secrets.privateKey,
      loginKey: secrets.loginKey,
      hardwareKey: _deviceKey(added.id, hard),
    );
  }

  Future<PanelSecrets> _dropHardware(PanelApi api, PanelSecrets secrets) async {
    final session = await api.keySession();
    await api.setLoginKeyScope(
      session,
      secrets.loginKey!.id,
      PanelTokenScope.write,
    );
    return PanelSecrets(
      privateKey: secrets.privateKey,
      loginKey: secrets.loginKey,
    );
  }

  Future<PanelSecrets> _backToToken(PanelApi api, PanelSecrets secrets) async {
    final created = await createPanelMyntraToken(api, await api.keySession());
    return PanelSecrets(token: created.secret, privateKey: secrets.privateKey);
  }

  /// Taking the everyday key's right to change things must work; removing a
  /// key is best effort, since one whose private half is gone signs nothing
  /// in and the account page can still remove it.
  Future<void> _forgetOldKeys(
    PanelApi api,
    PanelSecrets old,
    PanelSignInMode mode,
  ) async {
    final loginKey = old.loginKey;
    if (loginKey == null) {
      return;
    }
    if (mode == PanelSignInMode.hardware) {
      await api.setLoginKeyScope(
        await api.keySession(),
        loginKey.id,
        PanelTokenScope.read,
      );
      return;
    }
    final hardwareKey = old.hardwareKey;
    try {
      final session = await api.keySession();
      if (mode == PanelSignInMode.password) {
        await api.deleteLoginKey(session, loginKey.id);
      }
      if (hardwareKey != null) {
        await api.deleteLoginKey(session, hardwareKey.id);
      }
    } on Exception catch (e) {
      commonPrint.log(
        'panel login key cleanup failed: $e',
        logLevel: LogLevel.warning,
      );
    }
  }

  static PanelDeviceKey _deviceKey(int id, LoginKeyPair pair) => PanelDeviceKey(
    id: id,
    publicKey: pair.publicKey,
    privateKey: pair.privateKey,
  );
}
