import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The Helper that belongs to this copy of Myntra, and the core it is to start.
final class HelperSite {
  const HelperSite({
    required this.helper,
    required this.core,
    required this.protocol,
    this.bundled,
    this.ignoresCase = false,
  });

  /// [folder] is the one the program is in.
  const HelperSite.windows({required String folder, required String core})
    : this(
        helper: '$folder\\MyntraConcordHelper.exe',
        core: core,
        protocol: '9',
        ignoresCase: true,
      );

  const HelperSite.linux({required String folder, required String core})
    : this(helper: '$folder/MyntraConcordHelper', core: core, protocol: '7');

  /// An update brings a new [bundled] one, and the installed one stays as it is until
  /// the user installs it again.
  const HelperSite.macOS({required String bundled, required String core})
    : this(
        helper:
            '/Library/Application Support/Myntra Concord/MyntraConcordHelper',
        core: core,
        protocol: '7',
        bundled: bundled,
      );

  final String helper;
  final String core;

  /// The version both sides have to speak.
  final String protocol;
  final String? bundled;
  final bool ignoresCase;

  /// After an update Linux says `… (deleted)` for a Helper that still runs as it was.
  bool isHelper(String path) => ignoresCase
      ? path.trim().toLowerCase() == helper.toLowerCase()
      : path.trim() == helper;
}

/// Files are tens of megabytes, so none of this happens on the interface's thread.
class HelperFiles {
  Future<String>? _coreHash;
  ({Object files, bool isSame})? _compared;

  /// Kept once it is known. What could not be read is tried again the next time.
  Future<String> coreHash(String path) async {
    final hash = _coreHash ??= Isolate.run(() => _hash(path));
    try {
      return await hash;
    } on Object {
      if (identical(_coreHash, hash)) {
        _coreHash = null;
      }
      rethrow;
    }
  }

  /// Compared again only when one of them has changed.
  Future<bool> isSame(String one, String other) async {
    final first = await _look(one);
    final second = await _look(other);
    final files = (first, second);
    final known = _compared;
    if (known != null && known.files == files) {
      return known.isSame;
    }
    final isSame =
        first.size == second.size &&
        await Isolate.run(() => _haveSameBytes(one, other));
    _compared = (files: files, isSame: isSame);
    return isSame;
  }

  static Future<({int size, DateTime modified})> _look(String path) async {
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.file) {
      throw PathNotFoundException(path, const OSError(), 'no such file');
    }
    return (size: stat.size, modified: stat.modified);
  }

  static Future<String> _hash(String path) async =>
      '${await sha256.bind(File(path).openRead()).single}';

  static bool _haveSameBytes(String one, String other) {
    const length = 1 << 16;
    final files = [File(one).openSync(), File(other).openSync()];
    final pieces = [Uint8List(length), Uint8List(length)];
    try {
      while (true) {
        final read = files[0].readIntoSync(pieces[0]);
        int matched = 0;
        while (matched < read) {
          final more = files[1].readIntoSync(pieces[1], matched, read);
          if (more == 0) {
            return false;
          }
          matched += more;
        }
        if (read == 0) {
          return files[1].readByteSync() < 0;
        }
        for (int at = 0; at < read; at++) {
          if (pieces[0][at] != pieces[1][at]) {
            return false;
          }
        }
      }
    } finally {
      for (final file in files) {
        file.closeSync();
      }
    }
  }
}
