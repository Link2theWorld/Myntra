part of 'main_concord.dart';

/// Another program that keeps the lock of the TUN from a Core that lets it go.
/// Any program can read the name while a Core has it, an administrator without.
final class _LockHolder {
  _LockHolder._(this._process);

  final Process _process;

  static Future<String> name() async {
    final record = File(
      p.join(
        Platform.environment['ProgramData']!,
        'Myntra Concord',
        'Update',
        'adapter',
      ),
    );
    return (await record.readAsLines())[1];
  }

  static Future<_LockHolder> open(String name) async {
    final process = await Process.start('powershell.exe', [
      '-NoProfile',
      '-Command',
      """
try { \$lock = [Threading.Mutex]::OpenExisting('Global\\$name', 'Synchronize') }
catch { "\$_"; exit 1 }
'held'
try { [void]\$lock.WaitOne() } catch [Threading.AbandonedMutexException] {}
Start-Sleep 600
""",
    ]);
    final first = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    _check('another program has the lock of the TUN', first == 'held', first);
    return _LockHolder._(process);
  }

  Future<void> close() async {
    _process.kill();
    await _process.exitCode;
  }
}

Future<void> _heldLock(_App app, _Probes probes) async {
  final name = await _LockHolder.name();
  var holder = await _LockHolder.open(name);
  await _kill(_core);
  await app.start();
  await _expectAnswer(
    (answer) => answer == 'via-A',
    'a Core started while its lock is held works',
  );
  final next = await _LockHolder.name();
  _check('it has another lock', next != name);
  await holder.close();

  holder = await _LockHolder.open(next);
  probes.guarded = false;
  await app.service.stopListener();
  await _expectAnswer(_isDirect, 'a stop opens the network, lock held');
  Object? refusal;
  try {
    await app.service.startListener();
  } catch (error) {
    refusal = error;
  }
  probes.guarded = true;
  _check(
    'the same Core cannot start, and the app asks for another',
    concordNeedsNewCore(refusal),
    refusal,
  );
  await _expectAnswer((answer) => answer == null, 'the block waits for it');
  await app.start();
  await _expectAnswer((answer) => answer == 'via-A', 'a run after that works');
  await holder.close();
  probes.report();
}

/// The app's own actions on the service of [app], as the Connect button and the
/// watch on the Wi-Fi name call them.
ProviderContainer _appActions(_App app) {
  loadAppLocalizations(const Locale('en'));
  final container = globalState.container = ProviderContainer(
    overrides: [
      safeModeProvider.overrideWithValue(false),
      coreHandlerProvider.overrideWithValue(
        // ignore: invalid_use_of_visible_for_testing_member
        CoreController.scoped(app.service),
      ),
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      currentProfileProvider.overrideWithValue(
        Profile.normal(label: 'e2e').copyWith(id: 1),
      ),
      setupStateProvider.overrideWith(
        (_, _) => const SetupState(
          profileId: 1,
          profileLastUpdateDate: null,
          profileType: ProfileType.file,
          rules: [],
          proxyGroups: [],
          addedRules: [],
          script: null,
          overrides: ProfileOverrides(),
        ),
      ),
      excludeSSIDsProvider.overrideWithValue(const ['Office']),
    ],
  );
  container.listen(currentSSIDProvider, (_, _) {});
  container.read(initProvider.notifier).value = true;
  container.read(authorizedTunEnableProvider.notifier).value =
      TunAuthorizationState.authorized;
  container
      .read(patchClashConfigProvider.notifier)
      .update((state) => state.copyWith(mode: Mode.global));
  return container;
}

Future<void> _heldLockInTheApp(_App app, _Probes probes) async {
  final container = _appActions(app);
  final setup = container.read(setupActionProvider.notifier);
  Future<void> join(String network) async {
    container.read(currentSSIDProvider.notifier).value = network;
    setup.syncSuspend();
  }

  _check('the app connects', await setup.setRunning(true));
  await _expectAnswer((answer) => answer == 'via-A', 'the app runs');
  var name = await _LockHolder.name();
  for (final (what, pause, resume) in [
    (
      'the Connect button',
      () => setup.setRunning(false),
      () => setup.setRunning(true),
    ),
    ('an excluded network', () => join('Office'), () => join('Home')),
  ]) {
    final holder = await _LockHolder.open(name);
    probes.guarded = false;
    await pause();
    await _expectAnswer(_isDirect, '$what opens the network, lock held');
    final resumed = resume();
    for (var i = 0; i < 400; i++) {
      final guard = await app.service.getGuardStatus();
      probes.guarded = const {
        GuardState.blocked,
        GuardState.protected,
      }.contains(guard.state);
      if (probes.guarded) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _check('$what blocks the machine before it goes on', probes.guarded);
    await resumed;
    await _expectAnswer(
      (answer) => answer == 'via-A',
      '$what goes on with a new Core by itself',
    );
    await _expectGuard(app, GuardState.protected, what);
    final next = await _LockHolder.name();
    _check('$what has another lock', next != name);
    name = next;
    await holder.close();
    probes.report();
  }
  probes.guarded = false;
  await setup.setRunning(false);
  await app.start();
  await _expectAnswer((answer) => answer == 'via-A', 'a run after the app');
  probes.guarded = true;
}

Future<void> _command(String program, List<String> arguments) async {
  final run = await Process.run(program, arguments);
  if (run.exitCode == 0) return;
  _say('$program $arguments exited with ${run.exitCode}: ${run.stdout}');
}

/// Leaves a folder that every account reads and only the system writes to.
Future<void> _closeToUsers(Directory folder) async {
  await _command('icacls.exe', [
    ...[folder.path, '/inheritance:r', '/grant:r'],
    ...['*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)RX'],
    '*S-1-5-32-545:(OI)(CI)RX',
  ]);
  for (final file in folder.listSync()) {
    await _command('icacls.exe', [file.path, '/reset']);
  }
}

/// The Core runs as SYSTEM but reads and writes the user's files as the user:
/// neither a link nor a folder closed to the user takes it where the user may
/// not write, and neither ends the run.
Future<void> _linkedLists(_App app, _Probes probes) async {
  final home = await appPath.homeDirPath;
  final lists = Directory(p.join(home, 'lists'));
  final system = Directory(
    p.join(Platform.environment['ProgramData']!, 'concord-e2e'),
  );
  final closed = Directory(p.join(lists.path, 'closed'));
  for (final folder in [lists, system, closed]) {
    await folder.create();
  }
  final old = jsonEncode({
    'proxies': [StandInKind.vless.node('old server', 1)],
  });
  final behind = {
    for (final name in ['folder', 'file', 'rules'])
      name: File(p.join(system.path, '$name.yaml')),
    'closed': File(p.join(closed.path, 'closed.yaml')),
  };
  for (final file in behind.values) {
    await file.writeAsString(old);
  }
  for (final (kind, link, to) in [
    ('Junction', p.join(lists.path, 'folder'), system.path),
    ('SymbolicLink', p.join(lists.path, 'file.yaml'), behind['file']!.path),
  ]) {
    await _powershell(
      "\$null = New-Item -ItemType $kind -Path '$link' -Target '$to'",
    );
    _check('$kind is made', await Link(link).exists());
  }
  for (final folder in [system, closed]) {
    await _closeToUsers(folder);
    Object? refusal;
    try {
      await File(p.join(folder.path, 'mine.txt')).writeAsString('x');
    } on FileSystemException catch (error) {
      refusal = error.osError;
    }
    _check(
      'only the system writes to ${p.basename(folder.path)}',
      refusal != null,
      refusal,
    );
  }

  final paths = {
    'plain': p.join(lists.path, 'plain.yaml'),
    'folder': p.join(lists.path, 'folder', 'folder.yaml'),
    'fresh': p.join(lists.path, 'folder', 'fresh.yaml'),
    'file': p.join(lists.path, 'file.yaml'),
    'closed': behind['closed']!.path,
  };
  Future<void> run() => app.setUp({
    'proxy-providers': {
      for (final MapEntry(:key, :value) in paths.entries)
        key: {
          ...{'type': 'http', 'url': 'http://$_target/servers/$key'},
          'path': value,
        },
    },
  });
  Future<void> works(String after) async {
    await _expectAnswer((answer) => answer == 'via-A', 'a run after $after');
    await _expectGuard(app, GuardState.protected, after);
  }

  await run();
  await works('links among its lists');
  for (final name in paths.keys) {
    final refusal = await _update(app, name);
    _check(
      'the list "$name" is ${name == 'plain' ? '' : 'not '}updated',
      (refusal == null) == (name == 'plain'),
      refusal,
    );
  }
  await works('updates of those lists');
  final plain = File(paths['plain']!);
  final written = await plain.exists() ? await plain.readAsString() : '';
  _check('the plain list is written', written.contains('plain server'));
  await _isTheUsers(plain);
  await _linkedRuleSet(app, probes, behind['rules']!);
  await run();
  await works('the same lists once more');

  final there = {
    for (final folder in [system, closed])
      for (final file in folder.listSync().whereType<File>())
        p.basename(file.path): await file.readAsString(),
  };
  _check(
    'nothing was written where only the system writes',
    there.length == behind.length && there.values.every((it) => it == old),
    there,
  );
  await app.setUp();
  await works('lists without links');
  probes.report();
}

Future<Object?> _update(_App app, String provider) => app.service
    .updateExternalProvider(provider)
    .then<Object?>((_) => null, onError: (Object error) => error);

Future<void> _isTheUsers(File file) async {
  final name = p.basename(file.path);
  final owner = await _powershell("(Get-Acl -LiteralPath '${file.path}').Sddl");
  // The system leaves its files to the administrators, as this user does, but
  // not to the same group.
  _check(
    '$name was made by the user',
    owner.startsWith('O:') && !owner.contains(RegExp('^O:SY|G:SY')),
    owner,
  );
  await file.writeAsString('mine', mode: FileMode.append);
  await file.delete();
  _check('the user changes and deletes $name', !await file.exists());
}

/// Only a run without the TUN takes the rule sets of a profile. The Core names
/// their files itself, in the folder it is given.
Future<void> _linkedRuleSet(_App app, _Probes probes, File behind) async {
  final home = Directory(await appPath.homeDirPath);
  Set<String> sets() => {
    for (final entry in home.listSync())
      if (RegExp(r'^[0-9a-f]{16}$').hasMatch(p.basename(entry.path)))
        entry.path,
  };
  final others = sets();
  probes.guarded = false;
  await app.service.stopListener();
  await app.setUp({
    'mode': 'rule',
    'tun': {'enable': false},
    'rule-providers': {
      'rules': {
        ...{'type': 'http', 'behavior': 'domain', 'format': 'text'},
        ...{'url': 'http://$_target/rules', 'proxy': 'A'},
      },
    },
    'rules': ['RULE-SET,rules,A', 'MATCH,A'],
  });
  await app.service.startListener();
  final failure = await _update(app, 'rules');
  _check('a rule set is updated', failure == null, failure);
  final added = sets().difference(others);
  _check('the Core keeps one file of it', added.length == 1, added);
  if (added.length == 1) {
    final file = File(added.single);
    _check('it is written', await file.readAsString() == _rules);
    await _isTheUsers(file);
    await _powershell(
      "\$null = New-Item -ItemType SymbolicLink -Path '${file.path}' "
      "-Target '${behind.path}'",
    );
    final refusal = await _update(app, 'rules');
    _check('a linked rule set is not updated', refusal != null, refusal);
    final status = await app.service.engineStates().first;
    _check('the run goes on', status.isReady, status.phase);
    await Link(file.path).delete();
  }
  await app.service.stopListener();
  await app.start();
  probes.guarded = true;
}

final _isOtherUser = Platform.environment['CONCORD_E2E_USER'] == 'other';

/// What "Run as another user" comes to: the Helper serves an account that is
/// not signed in, whose files the Core then cannot touch as that account.
Future<void> _asOtherUser() async {
  final a = await _Node.open('A');
  final b = await _Node.open('B');
  try {
    if (!await _helperReturns()) return;
    final app = await _App.open(a, b);
    await app.service.invokeMethod(
      method: CoreMethod.coreGuardStrict,
      arguments: true,
    );
    await _expectAnswer((answer) => answer == null, 'strict mode blocks first');
    final watch = Stopwatch()..start();
    Object? refusal;
    try {
      await app.start();
    } catch (error) {
      refusal = error;
    }
    _check(
      'an account that is not signed in is told so in time',
      refusal is CoreMethodException &&
          refusal.code == coreUserSignedOutCode &&
          watch.elapsed < const Duration(seconds: 30),
      '$refusal after ${watch.elapsed}',
    );
    _say('the Helper: ${await helperClient.log()}');
    final answers = [for (var i = 0; i < 3; i++) await _curl(_target)];
    _check('it opens nothing', answers.every((it) => it == null), answers);
    await app.service.close();
  } finally {
    await a.close();
    await b.close();
  }
}
