import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/common/panel_pairing_issue.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/panel_backup.g.dart';

const _recheckConcurrency = 4;
const _recheckTimeout = Duration(seconds: 20);
final _serverId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

@Riverpod(keepAlive: true)
PanelPairingsKdf panelPairingsKdf(Ref ref) => PanelPairingsKdf.standard;

/// Backs up and restores paired servers. A restore changes no server here,
/// and of their secrets only fills in one that is gone or undecodable.
@Riverpod(keepAlive: true)
class PanelBackup extends _$PanelBackup {
  @override
  void build() {}

  Future<Map<String, String>> documents({BackupPassword? password}) async {
    final servers = await ref
        .read(panelServersProvider.notifier)
        .ensureLoaded();
    final store = ref.read(secretStoreProvider);
    final entries = <PanelBackupEntry>[];
    if (password != null && store != null) {
      for (final server in servers) {
        final secret = await store.read(server.id);
        if (secret != null && secret.isNotEmpty) {
          entries.add(PanelBackupEntry(server: server, secret: secret));
        }
      }
    }
    return buildPanelBackupDocuments(
      servers: servers,
      entries: entries,
      password: password,
      kdf: ref.read(panelPairingsKdfProvider),
    );
  }

  Future<PanelBackupContents> read(String stagingDirPath) async {
    if (ref.read(secretStoreProvider) == null) {
      return PanelBackupContents.empty;
    }
    try {
      return await readPanelBackup(stagingDirPath);
    } catch (e) {
      _warn('panel backup unreadable', e);
      return const PanelBackupContents(
        notices: {PanelRestoreNotice.unreadable},
      );
    }
  }

  Future<PanelRestoreReport> restore(
    PanelBackupContents contents,
    List<PanelBackupEntry> entries,
  ) async {
    final store = ref.read(secretStoreProvider);
    final candidates = _candidates(contents.servers, entries);
    if (store == null || candidates.isEmpty) {
      return PanelRestoreReport(notices: contents.notices);
    }
    final notifier = ref.read(panelServersProvider.notifier);
    final local = await notifier.ensureLoaded();
    final byId = {for (final server in local) server.id: server};
    final byEndpoint = <String, PanelServer>{};
    for (final server in local) {
      byEndpoint.putIfAbsent(_endpoint(server), () => server);
    }
    final usedIds = {...byId.keys};
    final matched = <String>{};
    final offers = <String, _Candidate>{};
    final addedEndpoints = <String>{};
    final additions = <_Candidate>[];
    for (final candidate in candidates) {
      final endpoint = _endpoint(candidate.server);
      if (byId[candidate.server.id] ?? byEndpoint[endpoint] case final mine?) {
        matched.add(mine.id);
        if (candidate.secret != null && _endpoint(mine) == endpoint) {
          offers.putIfAbsent(mine.id, () => _Candidate(mine, candidate.secret));
        }
        continue;
      }
      if (!addedEndpoints.add(endpoint)) {
        continue;
      }
      final id = candidate.server.id;
      additions.add(
        _Candidate(
          _serverId.hasMatch(id) && usedIds.add(id)
              ? candidate.server
              : candidate.server.copyWith(id: _freshId(usedIds)),
          candidate.secret,
        ),
      );
    }
    final changes = _SecretChanges(store);
    final refilled = <PanelServer>[];
    for (final offer in offers.values) {
      if (await changes.fill(offer.server, offer.secret!)) {
        refilled.add(offer.server);
      }
    }
    final added = <PanelServer>[];
    for (final addition in additions) {
      added.add(await changes.place(addition.server, addition.secret, usedIds));
    }
    if (added.isNotEmpty) {
      try {
        await notifier.addAll(added);
      } catch (e) {
        _warn('panel restore not saved', e);
        await changes.undo();
        return PanelRestoreReport(
          kept: matched.length,
          notices: {...contents.notices, PanelRestoreNotice.saveFailed},
        );
      }
    }
    return _recheck(
      added: added,
      refilled: refilled,
      kept: matched.length - refilled.length,
      notices: contents.notices,
    );
  }

  /// A sealed record is authenticated, so it wins over the listed one.
  List<_Candidate> _candidates(
    List<PanelServer> servers,
    List<PanelBackupEntry> entries,
  ) {
    final sealed = <String, PanelBackupEntry>{};
    for (final entry in entries) {
      sealed.putIfAbsent(entry.server.id, () => entry);
    }
    final candidates = <_Candidate>[];
    for (final server in servers) {
      final entry = sealed.remove(server.id);
      candidates.add(
        entry == null
            ? _Candidate(server, null)
            : _Candidate(entry.server, entry.secret),
      );
    }
    for (final entry in sealed.values) {
      candidates.add(_Candidate(entry.server, entry.secret));
    }
    return candidates;
  }

  Future<PanelRestoreReport> _recheck({
    required List<PanelServer> added,
    required List<PanelServer> refilled,
    required int kept,
    required Set<PanelRestoreNotice> notices,
  }) async {
    final servers = [...refilled, ...added];
    for (final server in servers) {
      ref
        ..invalidate(panelApiProvider(server.id))
        ..invalidate(panelOverviewProvider(server.id))
        ..invalidate(panelLineListProvider(server.id))
        ..invalidate(panelVisitorsProvider(server.id));
    }
    final pool = TaskPool(_recheckConcurrency);
    final failures = await Future.wait([
      for (final server in servers) pool.run(() => _check(server.id)),
    ]);
    final working = <PanelServer>[];
    final needsPairing = <PanelNeedsPairing>[];
    final unreachable = <PanelServer>[];
    for (final (index, failure) in failures.indexed) {
      final server = servers[index];
      if (failure == null) {
        working.add(server);
      } else if (panelPairingIssueOf(failure) case final issue?) {
        needsPairing.add((server: server, issue: issue));
      } else {
        unreachable.add(server);
      }
    }
    return PanelRestoreReport(
      added: added.length,
      refilled: refilled.length,
      kept: kept,
      working: working,
      needsPairing: needsPairing,
      unreachable: unreachable,
      notices: notices,
    );
  }

  Future<Object?> _check(String id) async {
    try {
      await _status(id).timeout(_recheckTimeout);
      return null;
    } catch (e) {
      return e;
    }
  }

  Future<void> _status(String id) async {
    final api = await ref.read(panelApiProvider(id).future);
    await api.status();
  }
}

final class _Candidate {
  const _Candidate(this.server, this.secret);

  final PanelServer server;
  final String? secret;

  @override
  String toString() => '_Candidate(${server.id})';
}

final class _SecretChanges {
  _SecretChanges(this._store);

  final SecretStore _store;
  final _previous = <String, String?>{};

  /// True once [secret] stands in for a stored one gone or undecodable.
  Future<bool> fill(PanelServer server, String secret) async {
    try {
      final previous = await _store.read(server.id);
      if (PanelSecrets.decode(previous) != null) {
        return false;
      }
      _previous[server.id] = previous;
      await _store.write(server.id, secret);
      return true;
    } on Exception catch (e) {
      _warn('panel restore secret not stored', e);
      return false;
    }
  }

  /// A listed record is unauthenticated, so nothing left under its id may pair
  /// with it; a store that keeps such an entry moves the server to a fresh id.
  Future<PanelServer> place(
    PanelServer server,
    String? secret,
    Set<String> usedIds,
  ) async {
    var placed = server;
    try {
      final previous = await _store.read(server.id);
      if (previous != null) {
        await _store.delete(server.id);
      }
      _previous[server.id] = previous;
    } on Exception catch (e) {
      _warn('panel restore old secret not cleared', e);
      placed = server.copyWith(id: _freshId(usedIds));
      _previous[placed.id] = null;
    }
    if (secret != null) {
      try {
        await _store.write(placed.id, secret);
      } on Exception catch (e) {
        _warn('panel restore secret not stored', e);
      }
    }
    return placed;
  }

  Future<void> undo() async {
    for (final MapEntry(key: id, value: previous) in _previous.entries) {
      try {
        if (previous == null) {
          await _store.delete(id);
        } else {
          await _store.write(id, previous);
        }
      } on Exception catch (e) {
        _warn('panel restore secret rollback failed', e);
      }
    }
  }
}

void _warn(String message, Object error) => commonPrint.log(
  '$message: ${compactError(error)}',
  logLevel: LogLevel.warning,
);

String _endpoint(PanelServer server) => server.isSsh
    ? 'ssh ${server.sshHost.toLowerCase()} ${server.sshPort}'
    : 'direct ${normalizePanelUrl(server.url) ?? server.url}';

String _freshId(Set<String> used) {
  while (true) {
    final id = uniqueId;
    if (used.add(id)) {
      return id;
    }
  }
}
