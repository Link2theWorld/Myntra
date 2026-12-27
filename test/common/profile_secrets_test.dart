import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/concord_edition.dart';
import 'package:fl_clash/common/profile_secrets.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_panel.dart';

class _TrackingSecretStore extends FakeSecretStore {
  final writes = <String>[];
  final deletes = <String>[];

  @override
  Future<void> write(String account, String secret) async {
    writes.add(account);
    await super.write(account, secret);
  }

  @override
  Future<void> delete(String account) async {
    deletes.add(account);
    await super.delete(account);
  }
}

Profile _profile(
  int id, {
  ProfileType type = ProfileType.url,
  String label = 'Sub',
  String url = '',
  String ageSecretKey = '',
}) => Profile(
  id: id,
  type: type,
  label: label,
  url: url,
  ageSecretKey: ageSecretKey,
  autoUpdateDuration: Duration.zero,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database testDatabase;

  setUp(() {
    testDatabase = Database(NativeDatabase.memory());
  });

  tearDown(() async {
    resetConcordEditionForTest();
    await testDatabase.close();
  });

  group('profile secret store namespaces and platform limits', () {
    test('separates profile service names from panel service names', () {
      resetConcordEditionForTest(false);
      expect(profileSecretStoreServiceName(), 'Myntra profile');
      expect(secretStoreServiceName(), 'Myntra panel');
      expect(const LinuxLibsecretStore().effectiveService, 'Myntra profile');

      enableConcordEdition();
      expect(profileSecretStoreServiceName(), 'Myntra Concord profile');
      expect(secretStoreServiceName(), 'Myntra Concord panel');
      expect(
        const LinuxLibsecretStore().effectiveService,
        'Myntra Concord profile',
      );
      expect(
        const LinuxLibsecretStore(service: 'Custom').effectiveService,
        'Custom',
      );
    });

    test('profilePlatformSecretStore selects the platform service', () {
      resetConcordEditionForTest(false);
      final store = profilePlatformSecretStore();
      if (Platform.isMacOS) {
        expect(
          store,
          isA<MacosKeychainStore>().having(
            (s) => s.effectiveService,
            'effectiveService',
            'Myntra profile',
          ),
        );
      } else if (Platform.isWindows) {
        expect(
          store,
          isA<WindowsCredentialStore>().having(
            (s) => s.effectiveService,
            'effectiveService',
            'Myntra profile',
          ),
        );
      } else if (Platform.isLinux) {
        expect(
          store,
          anyOf(
            isNull,
            isA<LinuxLibsecretStore>().having(
              (s) => s.effectiveService,
              'effectiveService',
              'Myntra profile',
            ),
          ),
        );
      } else {
        expect(store, isNull);
      }
    });

    test('rejects Windows credential payloads over 2560 UTF-8 bytes', () async {
      const store = WindowsCredentialStore(service: 'Myntra profile');

      await expectLater(
        store.write('profile_1', 'a' * (windowsCredentialMaxBlobSize + 1)),
        throwsA(
          isA<SecretStoreException>()
              .having((e) => e.operation, 'operation', 'CredWrite')
              .having((e) => e.status, 'status', 1783),
        ),
      );
      await expectLater(
        store.write('profile_1', '€' * 854),
        throwsA(isA<SecretStoreException>()),
      );
    });

    test('falls back cleanly when Windows blob limit is exceeded', () async {
      const store = WindowsCredentialStore(service: 'Myntra profile');
      final secrets = ProfileSecrets(store: store);
      final oversizedUrl = 'https://example.com/${'a' * 2600}';
      final raw = _profile(1, url: oversizedUrl);
      await testDatabase.profiles.put(raw.toCompanion());

      final hydrated = await secrets.migrateAndHydrate([
        raw,
      ], database: testDatabase);

      expect(hydrated.single.url, oversizedUrl);
      final dbRow = (await testDatabase.profilesDao.query().get()).single;
      expect(dbRow.url, oversizedUrl);
    });

    test(
      'LinuxLibsecretStore degrades cleanly when libsecret is absent',
      () async {
        expect(LinuxLibsecretStore.tryOpen(), isNull);
        await expectLater(
          const LinuxLibsecretStore().read('profile_1'),
          throwsA(
            isA<SecretStoreException>().having(
              (e) => e.operation,
              'operation',
              'libsecret',
            ),
          ),
        );
      },
      skip: Platform.isLinux,
    );
  });

  group('ProfileSecrets migration and hydration', () {
    test('migrates plaintext url and ageSecretKey atomically', () async {
      final store = _TrackingSecretStore();
      final secrets = ProfileSecrets(store: store);
      final raw = _profile(
        10,
        url: 'https://sub.example.com/token-abc',
        ageSecretKey: 'AGE-SECRET-KEY-1EXAMPLEKEY',
      );
      await testDatabase.profiles.put(raw.toCompanion());

      final hydrated = await secrets.migrateAndHydrate([
        raw,
      ], database: testDatabase);

      expect(hydrated.single.url, raw.url);
      expect(hydrated.single.ageSecretKey, raw.ageSecretKey);

      final dbRow = (await testDatabase.profilesDao.query().get()).single;
      expect(dbRow.url, profileSecretSentinel);
      expect(dbRow.ageSecretKey, profileSecretSentinel);

      final stored = jsonDecode(store.secrets['profile_10']!) as Map;
      expect(stored, {'url': raw.url, 'ageSecretKey': raw.ageSecretKey});

      final coldSecrets = ProfileSecrets(store: store);
      final reloaded = await coldSecrets.migrateAndHydrate([
        dbRow,
      ], database: testDatabase);
      expect(reloaded.single.url, raw.url);
      expect(reloaded.single.ageSecretKey, raw.ageSecretKey);
    });

    test(
      'is idempotent after a crash between store write and DB scrub',
      () async {
        final store = _TrackingSecretStore();
        const url = 'https://sub.example.com/idempotent';
        const ageKey = 'AGE-SECRET-KEY-1CRASHSAFE';
        store.secrets['profile_11'] = jsonEncode({
          'url': url,
          'ageSecretKey': ageKey,
        });
        final raw = _profile(11, url: url, ageSecretKey: ageKey);
        await testDatabase.profiles.put(raw.toCompanion());

        final secrets = ProfileSecrets(store: store);
        final hydrated = await secrets.migrateAndHydrate([
          raw,
        ], database: testDatabase);

        expect(hydrated.single.url, url);
        expect(hydrated.single.ageSecretKey, ageKey);
        final dbRow = (await testDatabase.profilesDao.query().get()).single;
        expect(dbRow.url, profileSecretSentinel);
        expect(dbRow.ageSecretKey, profileSecretSentinel);
      },
    );

    test('preserves already-scrubbed field during partial migration', () async {
      final store = _TrackingSecretStore();
      const url = 'https://sub.example.com/partial';
      const ageKey = 'AGE-SECRET-KEY-1PARTIAL';
      store.secrets['profile_12'] = jsonEncode({'url': url});
      final raw = _profile(
        12,
        url: profileSecretSentinel,
        ageSecretKey: ageKey,
      );
      await testDatabase.profiles.put(raw.toCompanion());

      final secrets = ProfileSecrets(store: store);
      final hydrated = await secrets.migrateAndHydrate([
        raw,
      ], database: testDatabase);

      expect(hydrated.single.url, url);
      expect(hydrated.single.ageSecretKey, ageKey);
      final stored = jsonDecode(store.secrets['profile_12']!) as Map;
      expect(stored, {'url': url, 'ageSecretKey': ageKey});
      final dbRow = (await testDatabase.profilesDao.query().get()).single;
      expect(dbRow.url, profileSecretSentinel);
      expect(dbRow.ageSecretKey, profileSecretSentinel);
    });

    test('leaves SQLite untouched when store writes fail', () async {
      final store = _TrackingSecretStore()..failWrites = true;
      final secrets = ProfileSecrets(store: store);
      final raw = _profile(
        13,
        url: 'https://sub.example.com/keep-safe',
        ageSecretKey: 'AGE-SECRET-KEY-1KEEPSAFE',
      );
      await testDatabase.profiles.put(raw.toCompanion());

      final hydrated = await secrets.migrateAndHydrate([
        raw,
      ], database: testDatabase);

      expect(hydrated.single.url, raw.url);
      expect(hydrated.single.ageSecretKey, raw.ageSecretKey);
      final dbRow = (await testDatabase.profilesDao.query().get()).single;
      expect(dbRow.url, raw.url);
      expect(dbRow.ageSecretKey, raw.ageSecretKey);
      expect(store.secrets, isEmpty);
    });

    test(
      'never leaks sentinel when store entry is missing or unreadable',
      () async {
        final store = _TrackingSecretStore()..declined.add('profile_14');
        final secrets = ProfileSecrets(store: store);
        final missing = _profile(
          15,
          url: profileSecretSentinel,
          ageSecretKey: profileSecretSentinel,
        );
        final declined = _profile(
          14,
          url: profileSecretSentinel,
          ageSecretKey: profileSecretSentinel,
        );
        store.secrets['profile_16'] = jsonEncode({
          'url': profileSecretSentinel,
          'ageSecretKey': profileSecretSentinel,
        });
        final poisoned = _profile(
          16,
          url: profileSecretSentinel,
          ageSecretKey: profileSecretSentinel,
        );

        final hydrated = await secrets.migrateAndHydrate([
          declined,
          missing,
          poisoned,
        ], database: testDatabase);

        for (final profile in hydrated) {
          expect(profile.url, isEmpty);
          expect(profile.ageSecretKey, isEmpty);
        }
      },
    );

    test(
      'keeps plaintext intact with null store and never touches store',
      () async {
        final secrets = ProfileSecrets();
        final plain = _profile(
          20,
          url: 'https://sub.example.com/android',
          ageSecretKey: 'AGE-SECRET-KEY-1ANDROID',
        );
        final straySentinel = _profile(
          21,
          url: profileSecretSentinel,
          ageSecretKey: profileSecretSentinel,
        );
        await testDatabase.profilesDao.putAll([
          plain.toCompanion(),
          straySentinel.toCompanion(),
        ]);

        final hydrated = await secrets.migrateAndHydrate([
          plain,
          straySentinel,
        ], database: testDatabase);

        expect(hydrated[0].url, plain.url);
        expect(hydrated[0].ageSecretKey, plain.ageSecretKey);
        expect(hydrated[1].url, isEmpty);
        expect(hydrated[1].ageSecretKey, isEmpty);
        final rows = await testDatabase.profilesDao.query().get();
        expect(rows[0].url, plain.url);
      },
    );

    test(
      'skips empty file and custom profiles without touching store',
      () async {
        final store = _TrackingSecretStore();
        final secrets = ProfileSecrets(store: store);
        final fileProfile = _profile(
          30,
          type: ProfileType.file,
          label: 'Local',
        );
        final customProfile = _profile(
          31,
          type: ProfileType.custom,
          label: 'Custom',
        );

        final migrated = await secrets.migrateAndHydrate([
          fileProfile,
          customProfile,
        ], database: testDatabase);
        expect(migrated, [fileProfile, customProfile]);

        final preparedFile = await secrets.prepareForDb(fileProfile);
        final preparedCustom = await secrets.prepareForDb(customProfile);
        expect(preparedFile, fileProfile);
        expect(preparedCustom, customProfile);
        expect(store.reads, isEmpty);
        expect(store.writes, isEmpty);
        expect(store.deletes, isEmpty);
      },
    );

    test(
      'prepareForDb scrubs, deduplicates writes, and deletes on clear',
      () async {
        final store = _TrackingSecretStore();
        final secrets = ProfileSecrets(store: store);
        final urlProfile = _profile(40, url: 'https://sub.example.com/one');

        final first = await secrets.prepareForDb(urlProfile);
        expect(first.url, profileSecretSentinel);
        expect(first.ageSecretKey, isEmpty);
        expect(store.writes, ['profile_40']);

        final second = await secrets.prepareForDb(
          urlProfile.copyWith(selectedMap: const {'Proxy': 'HK'}),
        );
        expect(second.url, profileSecretSentinel);
        expect(store.writes, ['profile_40']);

        final cleared = await secrets.prepareForDb(
          urlProfile.copyWith(url: ''),
        );
        expect(cleared.url, isEmpty);
        expect(store.deletes, ['profile_40']);
        expect(store.secrets, isEmpty);
      },
    );

    test('delete removes the account from store and cache', () async {
      final store = _TrackingSecretStore();
      final secrets = ProfileSecrets(store: store);
      final raw = _profile(50, url: 'https://sub.example.com/delete-me');

      await secrets.prepareForDb(raw);
      expect(store.secrets.containsKey('profile_50'), isTrue);

      await secrets.delete(50);
      expect(store.secrets.containsKey('profile_50'), isFalse);
      expect(
        secrets
            .hydrateSync([raw.copyWith(url: profileSecretSentinel)])
            .single
            .url,
        isEmpty,
      );
    });

    test(
      'persistAndScrubAll rolls back added and modified store entries',
      () async {
        final store = _TrackingSecretStore();
        final originalPayload = jsonEncode({'url': 'https://old.example.com'});
        store.secrets['profile_60'] = originalPayload;
        final secrets = ProfileSecrets(store: store);

        final batch = await secrets.persistAndScrubAll([
          _profile(60, url: 'https://replaced.example.com'),
          _profile(61, url: 'https://added.example.com'),
        ]);

        expect(batch.profiles[0].url, profileSecretSentinel);
        expect(batch.profiles[1].url, profileSecretSentinel);
        expect(store.secrets['profile_60'], contains('replaced.example.com'));
        expect(store.secrets['profile_61'], contains('added.example.com'));

        await batch.rollback();

        expect(store.secrets['profile_60'], originalPayload);
        expect(store.secrets.containsKey('profile_61'), isFalse);
      },
    );
  });
}
