import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:myntra_native/myntra_native.dart';

import 'message_reader.dart';

/// Messages to and from one core, over a channel that is good for that core only. What
/// they mean is for whoever listens.
final class CoreLine {
  CoreLine(this._channel) {
    _channel.messages.listen(_onBytes, onDone: _onDone);
  }

  /// The channel is there before the core is started, which looks for it at once.
  static Future<CoreLine> open(CoreChannels channels) async =>
      CoreLine(await channels.open());

  static final _encoder = JsonUtf8Encoder();

  final CoreChannel _channel;
  final _reader = MessageReader();
  final _waiting = Queue<Uint8List>();
  final _closed = Completer<NativeFailure?>();
  late final _messages = StreamController<CoreMessage>(
    sync: true,
    onListen: _settle,
    onResume: _settle,
  );
  NativeFailure? _failure;
  int _owed = 0;
  bool _hasEnded = false;
  bool _isOver = false;

  /// What the core says about itself when it is greeted. Longer messages are refused.
  int longestMessage = 64 * 1024 * 1024;

  String get address => _channel.address;

  /// For the core's standard input, and for nothing else.
  String get secret => _channel.secret;

  void coreStarted({int? pid}) => _channel.coreStarted(pid: pid);

  Future<int?> get connected => _channel.connected;

  /// In the order they came, however long each takes to read. The core is held up when
  /// whoever listens falls behind.
  Stream<CoreMessage> get messages => _messages.stream;

  /// After the last message, and without a failure when the core hung up.
  Future<NativeFailure?> get closed => _closed.future;

  SendOutcome send(CoreMessage message, {bool urgent = false}) {
    final bytes = _encoder.convert(message);
    return bytes.length > longestMessage
        ? SendOutcome.tooLarge
        : _channel.send(
            bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
            urgent: urgent,
          );
  }

  /// Nothing comes after this. The core sees it at once, puts the network back and
  /// leaves by itself.
  Future<void> close() async {
    _end();
    await _channel.close();
  }

  void _onBytes(Uint8List bytes) {
    if (_isOver) {
      return;
    }
    if (_waiting.isNotEmpty || bytes.length >= readElsewhereFrom) {
      _waiting.add(bytes);
      if (_waiting.length == 1) {
        unawaited(_readWaiting());
      }
      return;
    }
    try {
      _tell(readMessage(bytes), bytes.length);
    } on FormatException {
      _giveUp();
    }
  }

  /// A short message behind a long one waits for it.
  Future<void> _readWaiting() async {
    while (_waiting.isNotEmpty && !_isOver) {
      final bytes = _waiting.first;
      try {
        final message = bytes.length < readElsewhereFrom
            ? readMessage(bytes)
            : await _reader.read(bytes);
        if (!_isOver) {
          _waiting.removeFirst();
          _tell(message, bytes.length);
        }
      } on Exception {
        _giveUp();
      }
    }
    if (_hasEnded) {
      _end();
    }
  }

  void _tell(CoreMessage message, int bytes) {
    _messages.add(message);
    _owed += bytes;
    if (!_messages.isPaused) {
      _settle();
    }
  }

  void _settle() {
    final owed = _owed;
    _owed = 0;
    if (owed > 0) {
      _channel.consumed(owed);
    }
  }

  void _giveUp() {
    if (!_isOver) {
      _failure = const NativeFailure(FailureKind.invalid, 'channel.garbled');
      _end();
      unawaited(_channel.close());
    }
  }

  void _onDone() {
    _hasEnded = true;
    if (_waiting.isEmpty) {
      _end();
    }
  }

  void _end() {
    if (_isOver) {
      return;
    }
    _isOver = true;
    _waiting.clear();
    _reader.close();
    unawaited(_finish());
  }

  Future<void> _finish() async {
    final delivered = _messages.close();
    if (_messages.hasListener) {
      await delivered;
    }
    _closed.complete(_failure ?? (_hasEnded ? await _channel.closed : null));
  }
}
