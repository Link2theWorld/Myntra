import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'assets.dart';
import 'context.dart';
import 'mynthe.dart';
import 'steps.dart';

const concordMacosApp = 'Myntra Concord.app';
const concordMacosBundleId = 'io.github.link2theworld.myntra.concord';
const concordWindowsRunner = 'Myntra Concord.exe';
const concordLinuxPackage = 'myntra-concord';
const concordLinuxBinary = 'myntra-concord';
const concordLinuxAppId = 'io.github.link2theworld.myntra.concord';
const concordLinuxHelper = 'MyntraConcordHelper';
const concordLinuxInstallRoot = '/usr/libexec/$concordLinuxPackage';
const concordDebSourcesPath =
    '/etc/apt/sources.list.d/$concordLinuxPackage.sources';
const concordDebKeyringPath = '/usr/share/keyrings/$concordLinuxPackage.asc';

/// What releases up to 5.2.0 call the Core. Their boot guards and the standard
/// edition look for the file, so macOS and Linux keep a link of that name.
const concordLegacyCore = 'concord';

const _concordLinuxCore = '$concordLinuxInstallRoot/mynthe';
const _concordLinuxLegacyCore = '$concordLinuxInstallRoot/$concordLegacyCore';
const concordRpmNotices = '/usr/share/licenses/$concordLinuxPackage/mynthe';
const concordDebNotices = '/usr/share/doc/$concordLinuxPackage/mynthe';

const _concordLinuxInstalledPaths = [
  '$concordLinuxInstallRoot/$concordLinuxBinary',
  _concordLinuxCore,
  _concordLinuxLegacyCore,
  '$concordLinuxInstallRoot/$concordLinuxHelper',
  '$concordLinuxInstallRoot/geodata/cn_domain.mrs',
  '$concordLinuxInstallRoot/geodata/cn_ip.mrs',
  '/usr/bin/$concordLinuxBinary',
  '/usr/share/applications/$concordLinuxAppId.desktop',
  '/usr/share/icons/hicolor/256x256/apps/$concordLinuxPackage.png',
  '/usr/share/pixmaps/$concordLinuxPackage.png',
];

final _setupBuildAssetsPattern = RegExp(
  r'^(    setup:\r?\n      build_assets: )(true|false)(\r?$)',
  multiLine: true,
);

Task _fetchMyntheStep(PackageContext context, MyntheTarget target) {
  final pin = readMynthePin(context.root);
  return Task(
    'fetch ${pin.archive(target)} into ${target.directory(context.root)}',
    () => fetchMynthe(context.root, target),
  );
}

Future<T> withSetupBuildAssetsDisabled<T>(
  String pubspecPath,
  Future<T> Function() action,
) async {
  final file = File(pubspecPath);
  final originalBytes = file.readAsBytesSync();
  final originalText = file.readAsStringSync();
  final matches = _setupBuildAssetsPattern.allMatches(originalText).length;
  if (matches != 1) {
    throw const PackageError(
      'Cannot find the setup build_assets switch in pubspec.yaml',
    );
  }
  final updatedText = originalText.replaceFirstMapped(
    _setupBuildAssetsPattern,
    (match) => '${match[1]}false${match[3]}',
  );
  final changed = updatedText != originalText;
  if (changed) file.writeAsStringSync(updatedText);
  var drifted = false;
  late final T result;
  try {
    result = await action();
  } finally {
    if (changed) {
      if (file.readAsStringSync() == updatedText) {
        file.writeAsBytesSync(originalBytes);
      } else {
        drifted = true;
      }
    }
  }
  if (drifted) {
    throw const PackageError(
      'pubspec.yaml changed during the build; restore setup build_assets manually',
    );
  }
  return result;
}

List<Step> planConcordBuild(PackageContext context, {required bool verbose}) {
  if (context.os == ReleaseOs.windows) {
    return [
      Command('powershell.exe', [
        '-NoProfile',
        '-File',
        context.path('tool/concord_windows.ps1'),
        '-Release',
        '-BuildName',
        context.buildName,
        '-BuildNumber',
        context.buildNumber,
      ], workingDirectory: context.root),
    ];
  }
  if (context.os == ReleaseOs.linux) {
    if (context.arch != ReleaseArch.amd64) {
      throw const PackageError(
        'Concord Linux packaging supports only amd64 (x86_64)',
      );
    }
    const triple = 'x86_64-unknown-linux-gnu';
    final target = MyntheTarget.of(context.os, context.arch);
    final executable = target.executable(context.root);
    final helperTarget = context.path('build/concord-helper');
    final helper = p.join(helperTarget, triple, 'release', 'helper');
    return [
      _fetchMyntheStep(context, target),
      Task(
        'build the Concord Linux Helper against the SHA256 of $executable',
        () async {
          final coreSha =
              '${await sha256.bind(File(executable).openRead()).first}';
          await Command(
            'cargo',
            [
              '+1.100.0',
              'build',
              '--locked',
              '--release',
              '--manifest-path',
              'services/helper/Cargo.toml',
              '--target',
              triple,
              '--target-dir',
              helperTarget,
            ],
            workingDirectory: context.root,
            environment: {'CORE_NAME': 'mynthe', 'CORE_SHA256': coreSha},
          ).run(verbose: verbose);
        },
      ),
      Task(
        'build the Concord Linux release bundle without the Go core build hook',
        () => withSetupBuildAssetsDisabled(
          context.path('pubspec.yaml'),
          () => Command(
            'flutter',
            [
              'build',
              'linux',
              '--release',
              '--no-pub',
              '--target=lib/main_concord.dart',
              '--dart-define-from-file=env.json',
              '--build-name',
              context.buildName,
              '--build-number',
              context.buildNumber,
              if (verbose) '--verbose',
            ],
            workingDirectory: context.root,
            environment: {
              'MYNTRA_CONCORD_EXE': executable,
              'MYNTRA_CONCORD_HELPER': helper,
            },
          ).run(verbose: verbose),
        ),
      ),
    ];
  }
  if (context.os != ReleaseOs.macos) {
    throw const PackageError(
      'Concord release packaging supports Windows, macOS and Linux',
    );
  }
  final target = MyntheTarget.of(context.os, context.arch);
  const triple = 'aarch64-apple-darwin';
  final helperTarget = context.path('build/concord-helper');
  return [
    _fetchMyntheStep(context, target),
    Command(
      'cargo',
      [
        '+1.100.0',
        'build',
        '--locked',
        '--release',
        '--manifest-path',
        'services/helper/Cargo.toml',
        '--target',
        triple,
        '--target-dir',
        helperTarget,
      ],
      workingDirectory: context.root,
      environment: {'CORE_NAME': 'mynthe'},
    ),
    Command(
      'flutter',
      [
        'build',
        'macos',
        '--release',
        '--target=lib/main_concord.dart',
        '--dart-define-from-file=env.json',
        '--build-name',
        context.buildName,
        '--build-number',
        context.buildNumber,
        if (verbose) '--verbose',
      ],
      workingDirectory: context.root,
      environment: {
        'XCODE_XCCONFIG_FILE': context.path(
          'macos/Runner/Configs/Concord.xcconfig',
        ),
        'MYNTRA_CONCORD_EXE': target.executable(context.root),
        'MYNTRA_CONCORD_HELPER': p.join(
          helperTarget,
          triple,
          'release',
          'helper',
        ),
        'MYNTRA_CONCORD_EXCLUDED_ARCHS': 'x86_64',
        'FLUTTER_MACOS_ARM64_ONLY': 'true',
      },
    ),
  ];
}

List<String> concordPayloadFailures(Iterable<String> paths, ReleaseOs os) {
  final files = {for (final path in paths) path.replaceAll('\\', '/')};
  final names = {
    for (final path in files) p.posix.basename(path).toLowerCase(),
  };
  final required = {
    ...switch (os) {
      ReleaseOs.windows => {
        concordWindowsRunner.toLowerCase(),
        'mynthe.exe',
        'wintun.dll',
        'wintun-license.txt',
        'myntraconcordhelper.exe',
      },
      ReleaseOs.macos => {
        'myntra concord',
        'mynthe',
        concordLegacyCore,
        'myntraconcordhelper',
      },
      ReleaseOs.linux => {
        concordLinuxBinary,
        'mynthe',
        concordLegacyCore,
        concordLinuxHelper.toLowerCase(),
      },
      _ => throw ArgumentError.value(os, 'os'),
    },
    'cn_domain.mrs',
    'cn_ip.mrs',
    'third-party-licenses.txt',
  };
  return [
    for (final name in required)
      if (!names.contains(name)) 'missing Concord payload $name',
    if (!files.any((path) => path.endsWith('/mynthe/LICENSE')))
      'missing the license of Mynthe',
    for (final name in names)
      if (name.startsWith('myntracore') ||
          name.startsWith('flclashcore') ||
          name.contains('helperservice') ||
          name.contains('cronet') ||
          ((os == ReleaseOs.windows || os == ReleaseOs.linux) &&
              name == 'manifest.json') ||
          (os == ReleaseOs.linux && name == 'flclash') ||
          name == 'concord.exe' ||
          name == 'enableloopback.exe' ||
          name == 'myntra.exe')
        'legacy payload $name',
  ];
}

List<String> concordLegacyCoreFailures(String? target) => [
  if (target != 'mynthe') 'the concord link points at $target, not mynthe',
];

/// [listing] has a line of path and link target for every file of the package.
List<String> concordRpmListingFailures(String listing) {
  final links = <String, String>{
    for (final line in listing.split('\n'))
      if (line.trim() case final line when line.isNotEmpty)
        line.split('\t').first: line.split('\t').skip(1).firstOrNull ?? '',
  };
  final normalized = links.keys.toSet();
  const requiredPaths = [
    ..._concordLinuxInstalledPaths,
    '/etc/yum.repos.d/$concordLinuxPackage.repo',
    '/etc/pki/rpm-gpg/RPM-GPG-KEY-$concordLinuxPackage',
    '$concordRpmNotices/LICENSE',
  ];
  return [
    ...concordPayloadFailures(normalized, ReleaseOs.linux),
    ...concordLegacyCoreFailures(links[_concordLinuxLegacyCore]),
    for (final requiredPath in requiredPaths)
      if (!normalized.contains(requiredPath))
        'missing Concord RPM path $requiredPath',
    for (final entry in normalized)
      if (_isForbiddenConcordLinuxPath(entry))
        'forbidden Concord RPM path $entry',
  ];
}

bool _isForbiddenConcordLinuxPath(String path) {
  return path.startsWith('/opt/') ||
      path.startsWith('/usr/share/FlClash') ||
      path.startsWith('/usr/share/$concordLinuxPackage');
}

final _debContentsLine = RegExp(r'^(\S)\S*\s+\S+\s+\d+\s+\S+\s+\S+\s+\.(/.*)$');

/// The kind (`-`, `d`, `l`, ...) of every entry `dpkg-deb --contents` lists and
/// where a link points, by its absolute path.
Map<String, ({String kind, String? target})> debContentsEntries(
  String listing,
) {
  return {
    for (final line in listing.split('\n'))
      if (_debContentsLine.firstMatch(line.trim()) case final match?)
        if (match[1] == 'l')
          match[2]!.split(' -> ').first: (
            kind: 'l',
            target: match[2]!.split(' -> ').last,
          )
        else
          _withoutTrailingSlash(match[2]!): (kind: match[1]!, target: null),
  };
}

String _withoutTrailingSlash(String path) =>
    path.length > 1 && path.endsWith('/')
    ? path.substring(0, path.length - 1)
    : path;

List<String> concordDebListingFailures(
  String contents, {
  required String conffiles,
}) {
  final entries = debContentsEntries(contents);
  final paths = entries.keys.where((path) => path != '/').toList();
  const requiredPaths = [
    ..._concordLinuxInstalledPaths,
    concordDebSourcesPath,
    concordDebKeyringPath,
    '$concordDebNotices/LICENSE',
  ];
  const launcher = '/usr/bin/$concordLinuxBinary';
  return [
    ...concordPayloadFailures(paths, ReleaseOs.linux),
    ...concordLegacyCoreFailures(entries[_concordLinuxLegacyCore]?.target),
    for (final requiredPath in requiredPaths)
      if (!entries.containsKey(requiredPath))
        'missing Concord deb path $requiredPath',
    if (entries[launcher] case final entry? when entry.kind != 'l')
      '$launcher is not a symbolic link',
    for (final entry in paths)
      if (_isForbiddenConcordLinuxPath(entry))
        'forbidden Concord deb path $entry',
    if (!conffiles
        .split('\n')
        .map((line) => line.trim())
        .contains(concordDebSourcesPath))
      'conffiles leaves out $concordDebSourcesPath',
  ];
}

List<String> concordDebFieldFailures(String fields, {required String version}) {
  final values = {
    for (final line in fields.split('\n'))
      if (line.indexOf(':') case final colon when colon > 0)
        line.substring(0, colon).trim(): line.substring(colon + 1).trim(),
  };
  return [
    for (final (field, expected) in [
      ('Package', concordLinuxPackage),
      ('Architecture', 'amd64'),
      ('Version', version),
    ])
      if (values[field] != expected)
        'deb $field is ${values[field]}, expected $expected',
  ];
}

Future<void> verifyConcordDeb(String path, {required String version}) async {
  final fields = await capture('dpkg-deb', [
    '--field',
    path,
    'Package',
    'Architecture',
    'Version',
  ]);
  final contents = await capture('dpkg-deb', ['--contents', path]);
  final conffiles = await capture('dpkg-deb', ['--info', path, 'conffiles']);
  final failures = [
    ...concordDebFieldFailures(fields, version: version),
    ...concordDebListingFailures(contents, conffiles: conffiles),
  ];
  if (failures.isNotEmpty) {
    throw PackageError('$path: ${failures.join('; ')}');
  }
}

bool isValidRpmSignatureOutput(String output) {
  return output
      .split('\n')
      .any(
        (line) => RegExp(r':\s+digests signatures OK$').hasMatch(line.trim()),
      );
}

Future<void> verifyConcordRpm(String path, {RpmSigning? signing}) async {
  final metadata = await capture('rpm', [
    '-qp',
    '--qf',
    '%{NAME}\n%{ARCH}\n',
    path,
  ]);
  final fields = metadata.split('\n').map((line) => line.trim()).toList();
  if (fields.length != 2 ||
      fields[0] != concordLinuxPackage ||
      fields[1] != 'x86_64') {
    throw PackageError('$path contains unexpected RPM metadata: $metadata');
  }
  final failures = concordRpmListingFailures(
    await capture('rpm', [
      '-qp',
      '--qf',
      r'[%{FILENAMES}\t%{FILELINKTOS}\n]',
      path,
    ]),
  );
  if (failures.isNotEmpty) {
    throw PackageError('$path: ${failures.join('; ')}');
  }
  if (signing != null) {
    if (!File(signing.publicKeyPath).existsSync()) {
      throw PackageError(
        'RPM GPG public key is missing at ${signing.publicKeyPath}',
      );
    }
    final db = await Directory.systemTemp.createTemp('concord-rpmdb-');
    try {
      await Command('rpm', [
        '--dbpath',
        db.path,
        '--import',
        signing.publicKeyPath,
      ]).run(verbose: false);
      final checked = await capture('rpm', ['--dbpath', db.path, '-K', path]);
      if (!isValidRpmSignatureOutput(checked)) {
        throw PackageError('$path failed RPM GPG signature check: $checked');
      }
    } finally {
      await db.delete(recursive: true);
    }
  }
}

/// With [root], the checkout it was just built from.
void verifyConcordBundle(String path, ReleaseOs os, {String? root}) {
  final entries = Directory(path).listSync(recursive: true, followLinks: false);
  final failures = [
    ...concordPayloadFailures(entries.map((entry) => entry.path), os),
    if (root != null) ...nativeLibraryFailures(path, os, root),
    if (os != ReleaseOs.windows)
      for (final entry in entries)
        if (p.basename(entry.path) == concordLegacyCore)
          ...concordLegacyCoreFailures(
            entry is Link ? entry.targetSync() : null,
          ),
  ];
  if (failures.isNotEmpty) throw PackageError('$path: ${failures.join('; ')}');
}

Future<void> verifyConcordDmg(String path) async {
  final mount = await Directory.systemTemp.createTemp('concord-dmg-');
  try {
    await Command('hdiutil', [
      'attach',
      path,
      '-nobrowse',
      '-readonly',
      '-noautoopen',
      '-mountpoint',
      mount.path,
    ]).run(verbose: false);
    try {
      final app = p.join(mount.path, concordMacosApp);
      verifyConcordBundle(mount.path, ReleaseOs.macos);
      final id = await capture('plutil', [
        '-extract',
        'CFBundleIdentifier',
        'raw',
        '-o',
        '-',
        p.join(app, 'Contents', 'Info.plist'),
      ]);
      if (id != concordMacosBundleId) {
        throw PackageError('$path contains the wrong app identity: $id');
      }
    } finally {
      await Command('hdiutil', ['detach', mount.path]).run(verbose: false);
    }
  } finally {
    await mount.delete();
  }
}

/// Installs twice, as an update does, and expects the Helper's service to keep
/// its account and to go with the app. The service takes no folder that other
/// accounts can write, such as the temporary one.
/// With an installer of an [older] release it also updates from that one and
/// goes back to it.
Future<void> verifyConcordInstaller(String path, {String? older}) async {
  final directory = Directory(
    p.join(Platform.environment['ProgramFiles']!, 'concord-installer-$pid'),
  );
  final helper = p.join(directory.path, '$_windowsService.exe');
  final uninstall = p.join(directory.path, 'unins000.exe');
  const silent = ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'];
  final log = File(p.join(Directory.systemTemp.path, 'concord-installer.log'));
  Future<void> install(String installer) async {
    try {
      await Command(installer, [
        ...silent,
        '/SP-',
        '/DIR=${directory.path}',
        '/NOICONS',
        '/LOG=${log.path}',
      ]).run(verbose: false);
    } finally {
      if (log.existsSync()) stdout.writeln(log.readAsStringSync());
    }
  }

  try {
    await install(path);
    if (!log.readAsStringSync().contains(
      'The Helper checked ${directory.path}: 0',
    )) {
      throw const PackageError('the Helper refuses to run from Program Files');
    }
    verifyConcordBundle(directory.path, ReleaseOs.windows);
    _requireStaticRuntime(helper);
    final sid = await _windowsAccountSid();
    await Command(helper, ['install', '--owner-sid', sid]).run(verbose: false);
    final registered = await _helperImagePath();
    final adapter = _adapterRecord.readAsStringSync();
    await _leaveSystemProxy();
    for (final installer in [?older, path]) {
      await install(installer);
      if (installer == path) {
        verifyConcordBundle(directory.path, ReleaseOs.windows);
      }
      if (!await _usesSystemProxy()) {
        throw const PackageError('an update took the system proxy of its run');
      }
      final updated = await _helperImagePath();
      if (!registered.contains(sid) || updated != registered) {
        throw PackageError(
          '$_windowsService changed from "$registered" to "$updated"',
        );
      }
      if (_adapterRecord.readAsStringSync() != adapter) {
        throw const PackageError('an update gives the TUN another number');
      }
    }
    await _verifyHelperUninstall(helper);
    await Command(helper, ['install', '--owner-sid', sid]).run(verbose: false);
    if (_adapterRecord.readAsStringSync() == adapter) {
      throw const PackageError('a new Helper numbers the TUN as the last one');
    }
  } finally {
    if (File(uninstall).existsSync()) {
      await Command(uninstall, silent).run(verbose: false);
    }
    await _deleteOnceUninstalled(directory, uninstall);
  }
  final left = await _helperImagePath();
  if (left.isNotEmpty) {
    throw PackageError('$_windowsService is left behind: $left');
  }
  if (_helperData.existsSync()) {
    throw PackageError('${_helperData.path} is left behind');
  }
  if (await _usesSystemProxy()) {
    throw const PackageError('the system proxy is left on a closed port');
  }
}

Directory get _helperData =>
    Directory(p.join(Platform.environment['ProgramData']!, 'Myntra Concord'));

/// What the Helper tells the adapter of the Core by.
File get _adapterRecord => File(p.join(_helperData.path, 'Update', 'adapter'));

/// The uninstaller deletes the whole folder, which hides what this leaves.
Future<void> _verifyHelperUninstall(String helper) async {
  final beside = File(p.join(_adapterRecord.parent.path, 'beside-the-record'))
    ..createSync();
  for (final action in ['uninstall', '--release-kill-switch']) {
    await Command(helper, [action]).run(verbose: false);
  }
  if (_adapterRecord.existsSync()) {
    throw const PackageError('the Helper leaves the number of the TUN behind');
  }
  if (!beside.existsSync()) {
    throw const PackageError('the Helper deletes more than its own record');
  }
}

const _internetSettings =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

/// What an app that was killed leaves behind: the port of a run that is gone.
Future<void> _leaveSystemProxy() async {
  for (final (name, type, value) in [
    ('ProxyServer', 'REG_SZ', '127.0.0.1:17893'),
    ('ProxyEnable', 'REG_DWORD', '1'),
  ]) {
    await Command('reg', [
      ...['add', _internetSettings, '/v', name],
      ...['/t', type, '/d', value, '/f'],
    ]).run(verbose: false);
  }
}

Future<bool> _usesSystemProxy() async {
  final value = await capture('reg', [
    ...['query', _internetSettings, '/v', 'ProxyEnable'],
  ]);
  return value.contains('0x1');
}

/// The installer runs the Helper from a folder of its own, where a computer
/// without the C++ runtime has nothing to load it from.
void _requireStaticRuntime(String helper) {
  final runtime = RegExp(
    r'(vcruntime|msvcp)140\w*\.dll',
    caseSensitive: false,
  ).firstMatch(latin1.decode(File(helper).readAsBytesSync()));
  if (runtime != null) {
    throw PackageError('$_windowsService needs ${runtime[0]}');
  }
}

const _windowsService = 'MyntraConcordHelper';

Future<String> _helperImagePath() async {
  const key = r'HKLM\SYSTEM\CurrentControlSet\Services\' + _windowsService;
  final value = await Process.run('reg', ['query', key, '/v', 'ImagePath']);
  return value.exitCode == 0 ? '${value.stdout}'.trim() : '';
}

Future<String> _windowsAccountSid() async {
  // Git Bash puts a `whoami` of its own first.
  final whoami = p.join(
    Platform.environment['SystemRoot'] ?? r'C:\Windows',
    'System32',
    'whoami.exe',
  );
  final account = await capture(whoami, ['/user', '/fo', 'csv', '/nh']);
  return account.split(',').last.replaceAll('"', '');
}

Future<void> _deleteOnceUninstalled(
  Directory directory,
  String uninstall,
) async {
  for (var second = 0; directory.existsSync(); second++) {
    if (second == 120) {
      throw PackageError('${directory.path} is still in use after 2 minutes');
    }
    if (second > 0) await Future<void>.delayed(const Duration(seconds: 1));
    if (File(uninstall).existsSync()) continue;
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      continue;
    }
  }
}
