import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/panel.g.dart';

Duration? _noRetry(int retryCount, Object error) => null;

typedef PanelApiFactory = PanelApi Function(PanelServer server, String token);

@Riverpod(keepAlive: true)
SecretStore? secretStore(Ref ref) => platformSecretStore();

@Riverpod(keepAlive: true)
PanelApiFactory panelApiFactory(Ref ref) =>
    (server, token) => PanelApi(
      url: server.url,
      token: token,
      fingerprint: server.fingerprint,
      findProxy: request.proxyFor,
    );

@Riverpod(keepAlive: true)
class PanelServers extends _$PanelServers with AutoDisposeNotifierMixin {
  var _restored = false;

  @override
  List<PanelServer> build() {
    unawaited(_restore());
    return const [];
  }

  Future<void> _restore() async {
    final saved = await preferences.getPanelServers();
    if (!ref.mounted) return;
    _restored = true;
    final added = state;
    value = [
      for (final server in saved)
        if (added.none((item) => item.id == server.id)) server,
      ...added,
    ];
    if (added.isNotEmpty) _save();
  }

  void put(PanelServer server) {
    final index = state.indexWhere((item) => item.id == server.id);
    value = index == -1
        ? [...state, server]
        : (List.of(state)..[index] = server);
    _save();
  }

  void remove(String id) {
    value = [
      for (final server in state)
        if (server.id != id) server,
    ];
    _save();
  }

  void _save() {
    if (!_restored) return;
    unawaited(preferences.savePanelServers(state));
  }
}

@Riverpod(keepAlive: true)
PanelServer? panelServer(Ref ref, String id) => ref.watch(
  panelServersProvider.select(
    (servers) => servers.firstWhereOrNull((server) => server.id == id),
  ),
);

@Riverpod(keepAlive: true, retry: _noRetry)
Future<PanelApi> panelApi(Ref ref, String id) async {
  final server = ref.watch(panelServerProvider(id));
  final store = ref.watch(secretStoreProvider);
  if (server == null || store == null) {
    throw const PanelTokenMissingException();
  }
  final token = await store.read(id);
  if (token == null || token.isEmpty) {
    throw const PanelTokenMissingException();
  }
  final api = ref.watch(panelApiFactoryProvider)(server, token);
  ref.onDispose(api.close);
  return api;
}

@Riverpod(retry: _noRetry)
Future<PanelOverview> panelOverview(Ref ref, String id) async {
  final api = await ref.watch(panelApiProvider(id).future);
  final [status, engine] = await Future.wait<Object>([
    api.status(),
    api.engine(),
  ]);
  return (status: status as PanelStatus, engine: engine as PanelEngine);
}

@Riverpod(retry: _noRetry)
Future<List<PanelLine>> panelLines(Ref ref, String id) async {
  final api = await ref.watch(panelApiProvider(id).future);
  return api.lines();
}

@Riverpod(retry: _noRetry)
Future<List<PanelVisitor>> panelVisitors(Ref ref, String id) async {
  final api = await ref.watch(panelApiProvider(id).future);
  return api.visitors();
}

/// Asked whether to trust a certificate the system does not, by its SHA-256.
typedef PanelCertificatePrompt = Future<bool> Function(String fingerprint);

@Riverpod(keepAlive: true)
class PanelActions extends _$PanelActions {
  @override
  void build() {}

  SecretStore get _store =>
      ref.read(secretStoreProvider) ??
      (throw const SecretStoreException('unavailable', 0));

  /// Null when the user declined the panel's certificate. The token is
  /// stored only once the panel has answered with it.
  Future<PanelServer?> pair(
    PanelPairing pairing, {
    required PanelCertificatePrompt trustCertificate,
  }) async {
    final store = _store;
    final existing = ref
        .read(panelServersProvider)
        .firstWhereOrNull((server) => server.url == pairing.url);
    var server = PanelServer(
      id: existing?.id ?? uniqueId,
      name: pairing.name,
      url: pairing.url,
      fingerprint: pairing.fingerprint,
    );
    try {
      await _probe(server, pairing.token);
    } on PanelCertificateException catch (e) {
      if (e.changed || e.presented.isEmpty) rethrow;
      if (!await trustCertificate(e.presented)) return null;
      server = server.copyWith(fingerprint: e.presented);
      await _probe(server, pairing.token);
    }
    await store.write(server.id, pairing.token);
    ref.read(panelServersProvider.notifier).put(server);
    ref.invalidate(panelApiProvider(server.id));
    return server;
  }

  Future<void> _probe(PanelServer server, String token) async {
    final api = ref.read(panelApiFactoryProvider)(server, token);
    try {
      await api.status();
    } finally {
      api.close();
    }
  }

  Future<void> remove(PanelServer server) async {
    await _store.delete(server.id);
    ref.read(panelServersProvider.notifier).remove(server.id);
    ref.invalidate(panelApiProvider(server.id));
  }

  Future<PanelApi> _api(String id) => ref.read(panelApiProvider(id).future);

  Future<void> restartEngine(String id) async {
    await (await _api(id)).restartEngine();
    ref.invalidate(panelOverviewProvider(id));
  }

  Future<void> setLineEnabled(String id, int lineId, bool enabled) async {
    try {
      await (await _api(id)).setLineEnabled(lineId, enabled);
    } finally {
      ref.invalidate(panelLinesProvider(id));
    }
  }

  Future<void> setVisitorEnabled(String id, int visitorId, bool enabled) async {
    try {
      await (await _api(id)).setVisitorEnabled(visitorId, enabled);
    } finally {
      ref.invalidate(panelVisitorsProvider(id));
      ref.invalidate(panelOverviewProvider(id));
    }
  }

  /// False when this device already has the visitor's subscription.
  Future<bool> importVisitor(PanelServer server, PanelVisitor visitor) async {
    final url = await (await _api(server.id)).subscriptionUrl(visitor.id);
    if (ref.read(profilesProvider).any((profile) => profile.url == url)) {
      return false;
    }
    await ref
        .read(profilesActionProvider.notifier)
        .addProfileFromLink(
          url,
          label: '${server.name} · ${visitor.name}',
          navigate: false,
        );
    return true;
  }
}
