import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

const profileSecretSentinel = 'secret://stored';

typedef _SecretPair = ({String url, String ageSecretKey});

bool isProfileSecretSentinel(String value) => value == profileSecretSentinel;

bool hasProfileSecretSentinel(Profile profile) =>
    isProfileSecretSentinel(profile.url) ||
    isProfileSecretSentinel(profile.ageSecretKey);

String profileSecretAccount(int profileId) => 'profile_$profileId';

final class ProfileSecretBatch {
  const ProfileSecretBatch({required this.profiles, required this.rollback});

  final List<Profile> profiles;
  final Future<void> Function() rollback;
}

class ProfileSecrets {
  ProfileSecrets({SecretStore? store}) : _store = store;

  final SecretStore? _store;
  final _cache = <int, _SecretPair>{};
  final _persisted = <int, _SecretPair>{};

  bool get hasStore => _store != null;

  bool hasUncachedSentinel(List<Profile> rows) => rows.any(
    (row) => hasProfileSecretSentinel(row) && !_cache.containsKey(row.id),
  );

  List<Profile> hydrateSync(List<Profile> rows) => [
    for (final row in rows) _hydrateRowSync(row),
  ];

  Future<List<Profile>> hydrate(List<Profile> rows) async {
    final result = <Profile>[];
    for (final row in rows) {
      result.add(await _hydrateRow(row));
    }
    return result;
  }

  Future<List<Profile>> migrateAndHydrate(
    List<Profile> rawProfiles, {
    required Database database,
  }) async {
    final result = <Profile>[];
    for (final row in rawProfiles) {
      final urlSentinel = isProfileSecretSentinel(row.url);
      final ageSentinel = isProfileSecretSentinel(row.ageSecretKey);
      final hasPlainUrl = row.url.isNotEmpty && !urlSentinel;
      final hasPlainAge = row.ageSecretKey.isNotEmpty && !ageSentinel;

      if (!urlSentinel && !ageSentinel && !hasPlainUrl && !hasPlainAge) {
        result.add(row);
        continue;
      }

      if (hasPlainUrl || hasPlainAge) {
        final existing = (urlSentinel || ageSentinel)
            ? (_cache[row.id] ?? await _readFromStore(row.id))
            : null;
        final pair = (
          url: urlSentinel ? (existing?.url ?? '') : row.url,
          ageSecretKey: ageSentinel
              ? (existing?.ageSecretKey ?? '')
              : row.ageSecretKey,
        );
        if (pair.url.isNotEmpty || pair.ageSecretKey.isNotEmpty) {
          _cache[row.id] = pair;
        }
        final hydrated = row.copyWith(
          url: pair.url,
          ageSecretKey: pair.ageSecretKey,
        );
        final store = _store;
        if (store != null &&
            (pair.url.isNotEmpty || pair.ageSecretKey.isNotEmpty)) {
          try {
            await store.write(profileSecretAccount(row.id), _encodePair(pair));
            _persisted[row.id] = pair;
            await _scrubRow(
              database,
              row.id,
              url: pair.url.isEmpty ? '' : profileSecretSentinel,
              ageSecretKey: pair.ageSecretKey.isEmpty
                  ? null
                  : profileSecretSentinel,
            );
          } on SecretStoreException catch (error) {
            _persisted.remove(row.id);
            _warn('profile secret migration failed for ${row.id}', error);
          }
        }
        result.add(hydrated);
        continue;
      }

      final stored = _cache[row.id] ?? await _readFromStore(row.id);
      result.add(
        row.copyWith(
          url: urlSentinel ? (stored?.url ?? '') : row.url,
          ageSecretKey: ageSentinel
              ? (stored?.ageSecretKey ?? '')
              : row.ageSecretKey,
        ),
      );
    }
    return result;
  }

  Future<Profile> prepareForDb(Profile profile) async {
    final resolved = hasProfileSecretSentinel(profile)
        ? await _hydrateRow(profile)
        : profile;
    if (resolved.url.isEmpty && resolved.ageSecretKey.isEmpty) {
      if (hasProfileSecretSentinel(profile)) {
        return profile;
      }
      _cache.remove(resolved.id);
      final hadPersisted = _persisted.remove(resolved.id) != null;
      if (hadPersisted && _store != null) {
        await _deleteFromStore(resolved.id);
      }
      return resolved;
    }

    final pair = (url: resolved.url, ageSecretKey: resolved.ageSecretKey);
    _cache[resolved.id] = pair;
    final store = _store;
    if (store == null) {
      return resolved;
    }
    if (_persisted[resolved.id] == pair) {
      return _scrubProfile(resolved);
    }
    try {
      await store.write(profileSecretAccount(resolved.id), _encodePair(pair));
      _persisted[resolved.id] = pair;
      return _scrubProfile(resolved);
    } on SecretStoreException catch (error) {
      _persisted.remove(resolved.id);
      _warn('profile secret write failed for ${resolved.id}', error);
      return resolved;
    }
  }

  Future<ProfileSecretBatch> persistAndScrubAll(List<Profile> profiles) async {
    final scrubbed = <Profile>[];
    final previousCache = <int, _SecretPair?>{};
    final previousPersisted = <int, _SecretPair?>{};
    final changedStore = <int, String?>{};
    final store = _store;

    for (final raw in profiles) {
      final profile = hasProfileSecretSentinel(raw)
          ? raw.copyWith(
              url: isProfileSecretSentinel(raw.url) ? '' : raw.url,
              ageSecretKey: isProfileSecretSentinel(raw.ageSecretKey)
                  ? ''
                  : raw.ageSecretKey,
            )
          : raw;
      previousCache.putIfAbsent(profile.id, () => _cache[profile.id]);
      previousPersisted.putIfAbsent(profile.id, () => _persisted[profile.id]);

      if (profile.url.isEmpty && profile.ageSecretKey.isEmpty) {
        final hadPersisted = _persisted.containsKey(profile.id);
        _cache.remove(profile.id);
        _persisted.remove(profile.id);
        if (store != null && hadPersisted) {
          final previousRaw = await _readRaw(profile.id);
          if (await _deleteFromStore(profile.id)) {
            changedStore.putIfAbsent(profile.id, () => previousRaw);
          }
        }
        scrubbed.add(profile);
        continue;
      }

      final pair = (url: profile.url, ageSecretKey: profile.ageSecretKey);
      _cache[profile.id] = pair;
      if (store == null) {
        scrubbed.add(profile);
        continue;
      }
      final previousRaw = changedStore.containsKey(profile.id)
          ? changedStore[profile.id]
          : await _readRaw(profile.id);
      try {
        await store.write(profileSecretAccount(profile.id), _encodePair(pair));
        changedStore.putIfAbsent(profile.id, () => previousRaw);
        _persisted[profile.id] = pair;
        scrubbed.add(_scrubProfile(profile));
      } on SecretStoreException catch (error) {
        _persisted.remove(profile.id);
        _warn('profile restore secret write failed for ${profile.id}', error);
        scrubbed.add(profile);
      }
    }

    Future<void> rollback() async {
      for (final MapEntry(:key, :value) in previousCache.entries) {
        if (value == null) {
          _cache.remove(key);
        } else {
          _cache[key] = value;
        }
      }
      for (final MapEntry(:key, :value) in previousPersisted.entries) {
        if (value == null) {
          _persisted.remove(key);
        } else {
          _persisted[key] = value;
        }
      }
      if (store == null) {
        return;
      }
      for (final MapEntry(:key, :value) in changedStore.entries) {
        try {
          if (value == null) {
            await store.delete(profileSecretAccount(key));
          } else {
            await store.write(profileSecretAccount(key), value);
          }
        } on SecretStoreException catch (error) {
          _warn('profile restore secret rollback failed for $key', error);
        }
      }
    }

    return ProfileSecretBatch(profiles: scrubbed, rollback: rollback);
  }

  Future<void> hydrateSnapshotDatabase(String snapshotPath) async {
    final snapshotDb = sqlite.sqlite3.open(snapshotPath);
    try {
      final rows = snapshotDb.select(
        'SELECT id, url, age_secret_key FROM profiles',
      );
      final updates = <(int, String, String?)>[];
      for (final row in rows) {
        final id = row['id'] as int;
        final url = row['url'] as String;
        final ageSecretKey = (row['age_secret_key'] as String?) ?? '';
        final urlSentinel = isProfileSecretSentinel(url);
        final ageSentinel = isProfileSecretSentinel(ageSecretKey);
        if (!urlSentinel && !ageSentinel) {
          continue;
        }
        final stored = _cache[id] ?? await _readFromStore(id);
        final hydratedUrl = urlSentinel ? (stored?.url ?? '') : url;
        final hydratedAge = ageSentinel
            ? (stored?.ageSecretKey ?? '')
            : ageSecretKey;
        updates.add((
          id,
          hydratedUrl,
          hydratedAge.isEmpty ? null : hydratedAge,
        ));
      }
      if (updates.isEmpty) {
        return;
      }
      snapshotDb.execute('BEGIN IMMEDIATE');
      try {
        final stmt = snapshotDb.prepare(
          'UPDATE profiles SET url = ?, age_secret_key = ? WHERE id = ?',
        );
        try {
          for (final (id, url, ageSecretKey) in updates) {
            stmt.execute([url, ageSecretKey, id]);
          }
        } finally {
          stmt.close();
        }
        snapshotDb.execute('COMMIT');
      } catch (_) {
        snapshotDb.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      snapshotDb.close();
    }
  }

  Future<void> delete(int profileId) async {
    _cache.remove(profileId);
    _persisted.remove(profileId);
    if (_store == null) {
      return;
    }
    await _deleteFromStore(profileId);
  }

  Profile _hydrateRowSync(Profile row) {
    final urlSentinel = isProfileSecretSentinel(row.url);
    final ageSentinel = isProfileSecretSentinel(row.ageSecretKey);
    if (!urlSentinel && !ageSentinel) {
      if (row.url.isNotEmpty || row.ageSecretKey.isNotEmpty) {
        _cache[row.id] = (url: row.url, ageSecretKey: row.ageSecretKey);
      }
      return row;
    }
    final cached = _cache[row.id];
    return row.copyWith(
      url: urlSentinel ? (cached?.url ?? '') : row.url,
      ageSecretKey: ageSentinel
          ? (cached?.ageSecretKey ?? '')
          : row.ageSecretKey,
    );
  }

  Future<Profile> _hydrateRow(Profile row) async {
    final urlSentinel = isProfileSecretSentinel(row.url);
    final ageSentinel = isProfileSecretSentinel(row.ageSecretKey);
    if (!urlSentinel && !ageSentinel) {
      if (row.url.isNotEmpty || row.ageSecretKey.isNotEmpty) {
        _cache[row.id] = (url: row.url, ageSecretKey: row.ageSecretKey);
      }
      return row;
    }
    final stored = _cache[row.id] ?? await _readFromStore(row.id);
    return row.copyWith(
      url: urlSentinel ? (stored?.url ?? '') : row.url,
      ageSecretKey: ageSentinel
          ? (stored?.ageSecretKey ?? '')
          : row.ageSecretKey,
    );
  }

  Future<_SecretPair?> _readFromStore(int profileId) async {
    final raw = await _readRaw(profileId);
    final pair = _decodePair(raw);
    if (pair != null) {
      _cache[profileId] = pair;
      _persisted[profileId] = pair;
    }
    return pair;
  }

  Future<String?> _readRaw(int profileId) async {
    final store = _store;
    if (store == null) {
      return null;
    }
    try {
      return await store.read(profileSecretAccount(profileId));
    } on SecretStoreException catch (error) {
      _warn('profile secret read failed for $profileId', error);
      return null;
    }
  }

  Future<bool> _deleteFromStore(int profileId) async {
    final store = _store;
    if (store == null) {
      return false;
    }
    try {
      await store.delete(profileSecretAccount(profileId));
      return true;
    } on SecretStoreException catch (error) {
      _warn('profile secret delete failed for $profileId', error);
      return false;
    }
  }

  static Profile _scrubProfile(Profile profile) => profile.copyWith(
    url: profile.url.isEmpty ? '' : profileSecretSentinel,
    ageSecretKey: profile.ageSecretKey.isEmpty ? '' : profileSecretSentinel,
  );

  static Future<void> _scrubRow(
    Database database,
    int id, {
    required String url,
    required String? ageSecretKey,
  }) async {
    await (database.update(
      database.profiles,
    )..where((t) => t.id.equals(id))).write(
      ProfilesCompanion(url: Value(url), ageSecretKey: Value(ageSecretKey)),
    );
  }

  static String _encodePair(_SecretPair pair) => jsonEncode({
    if (pair.url.isNotEmpty) 'url': pair.url,
    if (pair.ageSecretKey.isNotEmpty) 'ageSecretKey': pair.ageSecretKey,
  });

  static _SecretPair? _decodePair(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final rawUrl = decoded['url'];
      final rawAge = decoded['ageSecretKey'];
      final url = rawUrl is String && !isProfileSecretSentinel(rawUrl)
          ? rawUrl
          : '';
      final ageSecretKey = rawAge is String && !isProfileSecretSentinel(rawAge)
          ? rawAge
          : '';
      if (url.isEmpty && ageSecretKey.isEmpty) {
        return null;
      }
      return (url: url, ageSecretKey: ageSecretKey);
    } on FormatException {
      return null;
    }
  }

  static void _warn(String message, Object error) =>
      commonPrint.log('$message: $error', logLevel: LogLevel.warning);
}

final profileSecretsProvider = Provider<ProfileSecrets>((ref) {
  final store = Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : profilePlatformSecretStore();
  return ProfileSecrets(store: store);
});
