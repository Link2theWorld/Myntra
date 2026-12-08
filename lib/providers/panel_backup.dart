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

/// Backs up and restores paired servers; a restore never changes or removes
/// a server this computer already has, nor the secret stored for it.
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
      commonPrint.log(
        'panel backup unreadable: ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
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
    final localIds = {for (final server in local) server.id};
    final localEndpoints = {for (final server in local) _endpoint(server)};
    final usedIds = {...localIds};
    final addedEndpoints = <String>{};
    final additions = <_Addition>[];
    var kept = 0;
    for (final candidate in candidates) {
      final endpoint = _endpoint(candidate.server);
      if (localIds.contains(candidate.server.id) ||
          localEndpoints.contains(endpoint)) {
        kept++;
        continue;
      }
      if (!addedEndpoints.add(endpoint)) {
        continue;
      }
      final id = candidate.server.id;
      additions.add(
        _Addition(
          _serverId.hasMatch(id) && usedIds.add(id)
              ? candidate.server
              : candidate.server.copyWith(id: _freshId(usedIds)),
          candidate.secret,
        ),
      );
    }
    if (additions.isEmpty) {
      return PanelRestoreReport(kept: kept, notices: contents.notices);
    }
    final written = <String, String?>{};
    for (final addition in additions) {
      if (addition.secret case final secret?) {
        await _writeSecret(store, addition.server.id, secret, written);
      }
    }
    final added = [for (final addition in additions) addition.server];
    try {
      await notifier.addAll(added);
    } catch (e) {
      commonPrint.log(
        'panel restore not saved: ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
      for (final MapEntry(key: id, value: previous) in written.entries) {
        await _putBack(store, id, previous);
      }
      return PanelRestoreReport(
        kept: kept,
        notices: {...contents.notices, PanelRestoreNotice.saveFailed},
      );
    }
    return _recheck(added, kept: kept, notices: contents.notices);
  }

  /// A sealed record is authenticated, so it wins over the listed one.
  List<_Addition> _candidates(
    List<PanelServer> servers,
    List<PanelBackupEntry> entries,
  ) {
    final sealed = <String, PanelBackupEntry>{};
    for (final entry in entries) {
      sealed.putIfAbsent(entry.server.id, () => entry);
    }
    final candidates = <_Addition>[];
    for (final server in servers) {
      final entry = sealed.remove(server.id);
      candidates.add(
        entry == null
            ? _Addition(server, null)
            : _Addition(entry.server, entry.secret),
      );
    }
    for (final entry in sealed.values) {
      candidates.add(_Addition(entry.server, entry.secret));
    }
    return candidates;
  }

  Future<void> _writeSecret(
    SecretStore store,
    String id,
    String secret,
    Map<String, String?> written,
  ) async {
    String? previous;
    var cleared = false;
    try {
      previous = await store.read(id);
      cleared = true;
      await store.delete(id);
      await store.write(id, secret);
      written[id] = previous;
    } on Exception catch (e) {
      commonPrint.log(
        'panel restore secret not stored: ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
      if (cleared) {
        await _putBack(store, id, previous);
      }
    }
  }

  Future<void> _putBack(SecretStore store, String id, String? previous) async {
    try {
      if (previous == null) {
        await store.delete(id);
      } else {
        await store.write(id, previous);
      }
    } on Exception catch (e) {
      commonPrint.log(
        'panel restore secret rollback failed: ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<PanelRestoreReport> _recheck(
    List<PanelServer> added, {
    required int kept,
    required Set<PanelRestoreNotice> notices,
  }) async {
    for (final server in added) {
      ref
        ..invalidate(panelApiProvider(server.id))
        ..invalidate(panelOverviewProvider(server.id))
        ..invalidate(panelLineListProvider(server.id))
        ..invalidate(panelVisitorsProvider(server.id));
    }
    final pool = TaskPool(_recheckConcurrency);
    final failures = await Future.wait([
      for (final server in added) pool.run(() => _check(server.id)),
    ]);
    final working = <PanelServer>[];
    final needsPairing = <PanelNeedsPairing>[];
    final unreachable = <PanelServer>[];
    for (final (index, failure) in failures.indexed) {
      final server = added[index];
      if (failure == null) {
        working.add(server);
      } else if (panelPairingIssueOf(failure) case final issue?) {
        needsPairing.add((server: server, issue: issue));
      } else {
        unreachable.add(server);
      }
    }
    return PanelRestoreReport(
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

final class _Addition {
  const _Addition(this.server, this.secret);

  final PanelServer server;
  final String? secret;

  @override
  String toString() => '_Addition(${server.id})';
}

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
