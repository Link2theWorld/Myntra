import 'dart:io';

import 'package:flutter/foundation.dart';

/// For a second Myntra that no other check has caught, such as an older version. On
/// Linux and macOS nothing else here may open the file: closing it ends the lock.
final class DataFolderLock {
  static const fileName = 'Myntra.lock';
  static const _pause = Duration(milliseconds: 100);

  static final _takenCodes = Platform.isWindows
      ? const {33}
      : {Platform.isMacOS ? 35 : 11, 13};

  static final _keptOpen = <DataFolderLock>{};

  final RandomAccessFile _file;

  DataFolderLock._(this._file);

  /// Null when another Myntra keeps it for all of [patience].
  static Future<DataFolderLock?> take(
    String folder, {
    Duration patience = const Duration(seconds: 12),
  }) async {
    await Directory(folder).create(recursive: true);
    final path = '$folder${Platform.pathSeparator}$fileName';
    final file = await File(path).open(mode: FileMode.append);
    final waited = Stopwatch()..start();
    while (!await _isLocked(file)) {
      if (waited.elapsed >= patience) {
        await file.close();
        return null;
      }
      await Future<void>.delayed(_pause);
    }
    final lock = DataFolderLock._(file);
    _keptOpen.add(lock);
    return lock;
  }

  /// A file system without locks is no reason not to start.
  static Future<bool> _isLocked(RandomAccessFile file) async {
    try {
      await file.lock();
      return true;
    } on FileSystemException catch (error) {
      return !_takenCodes.contains(error.osError?.errorCode);
    }
  }

  @visibleForTesting
  Future<void> release() async {
    _keptOpen.remove(this);
    await _file.close();
  }
}
