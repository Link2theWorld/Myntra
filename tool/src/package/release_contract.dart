import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_signature.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'manifest.dart';
import 'steps.dart';

const releaseNotesTemplate = '.github/release_template.md';

typedef ReleaseLookup = ({String reader, String name});

List<String> releaseNotesAssetNames(String template, String version) {
  return [
    for (final match in RegExp(
      r'releases/download/TAG/([^"]+)"',
    ).allMatches(template))
      _placeholderFree(match[1]!.replaceAll('VERSION', version)),
  ];
}

List<String> updaterAssetNames(String version) {
  final assets = {
    for (final abi in Abi.values) ?selfUpdateAssetFor(abi, replaceable: true),
  };
  return [
    for (final asset in assets)
      releaseAssetName(
        version: version,
        os: asset.os,
        arch: asset.arch,
        form: asset.form,
        extension: asset.extension,
      ),
  ];
}

/// Intel macOS and Windows ARM64 stay on concord-v3.5.0, so a Concord release
/// ships only Windows x64, Apple silicon and Linux x64. Windows gets the
/// installer alone: the Helper takes no folder that programs running as the user
/// can change, which is where a portable copy lives.
List<String> concordReleaseAssets(String version) => [
  for (final (os, arch, form, extension) in [
    (ReleaseOs.windows, ReleaseArch.amd64, ReleaseForm.setup, 'exe'),
    (ReleaseOs.macos, ReleaseArch.arm64, null, 'dmg'),
    (ReleaseOs.linux, ReleaseArch.amd64, null, 'rpm'),
    (ReleaseOs.linux, ReleaseArch.amd64, null, 'deb'),
  ])
    releaseAssetName(
      line: ReleaseLine.concord,
      version: version,
      os: os,
      arch: arch,
      form: form,
      extension: extension,
    ),
];

/// The release workflow builds the one ABI phones of the last years run.
List<String> androidReleaseAssets(String version) => [
  releaseAssetName(
    line: ReleaseLine.android,
    version: version,
    os: ReleaseOs.android,
    arch: ReleaseArch.arm64,
    extension: 'apk',
  ),
];

List<ReleaseLookup> releaseLookups(String root, String version) {
  final template = File(p.join(root, releaseNotesTemplate)).readAsStringSync();
  return [
    for (final name in releaseNotesAssetNames(template, version))
      (reader: releaseNotesTemplate, name: name),
    for (final name in [
      ...updaterAssetNames(version),
      releaseChecksumsName(version),
      releaseSignatureName(version),
    ])
      (reader: 'in-app updater', name: name),
  ];
}

/// Every lookup the release gathered in [directory] would fail, as one line
/// each; empty when the release serves them all.
Future<List<String>> releaseContractFailures(
  String root,
  String directory, {
  String publicKey = updateSigningPublicKey,
}) async {
  final entries = readManifest(directory);
  final version = releaseVersionIn(directory);
  final line = releaseLineIn(directory);
  final edition = switch (line) {
    ReleaseLine.concord => (
      name: 'Concord',
      assets: concordReleaseAssets(version),
    ),
    ReleaseLine.android => (
      name: 'Android',
      assets: androidReleaseAssets(version),
    ),
    _ => null,
  };
  final present = {
    for (final file in Directory(directory).listSync().whereType<File>())
      p.basename(file.path),
  };
  final assets = edition?.assets ?? updaterAssetNames(version);
  final checksums = releaseChecksumsName(version, line: line);
  final signature = releaseSignatureName(version, line: line);
  final lookups = edition == null
      ? releaseLookups(root, version)
      : [
          for (final name in [...assets, checksums, signature])
            (reader: '${edition.name} release', name: name),
        ];
  final failures = <String>[
    for (final lookup in lookups)
      if (!present.contains(lookup.name))
        '${lookup.reader} looks for ${lookup.name}, which is missing',
  ];
  if (!present.contains(checksums)) return failures;
  final sumsBytes = File(p.join(directory, checksums)).readAsBytesSync();
  if (present.contains(signature) &&
      !await verifyReleaseChecksums(
        sumsBytes,
        File(p.join(directory, signature)).readAsStringSync(),
        publicKey: publicKey,
      )) {
    failures.add(
      'in-app updater finds $signature does not sign $checksums '
      'with updateSigningPublicKey',
    );
  }
  final sums = utf8.decode(sumsBytes);
  final digests = {for (final entry in entries) entry.name: entry.sha256};
  for (final name in assets) {
    if (!present.contains(name)) continue;
    final digest = digests[name];
    if (digest == null) {
      failures.add('in-app updater finds no sha256 for $name in the manifest');
    } else if (releaseChecksum(sums, name) != digest) {
      failures.add(
        'in-app updater finds no matching sha256 for $name in $checksums',
      );
    }
    if (edition != null) {
      final path = p.join(directory, name);
      final actual = (await sha256.bind(File(path).openRead()).first)
          .toString();
      if (actual != digest) {
        failures.add('$name differs from its signed manifest');
      }
    }
  }
  if (edition != null) {
    for (final name in present.difference({
      ...assets,
      checksums,
      signature,
      manifestName,
    })) {
      failures.add('unexpected ${edition.name} release file $name');
    }
  }
  return failures;
}

String _placeholderFree(String name) {
  if (RegExp(r'\$\{|#\{|TAG|LINE').hasMatch(name)) {
    throw PackageError(
      '$releaseNotesTemplate names $name, with a placeholder left in it',
    );
  }
  return name;
}
