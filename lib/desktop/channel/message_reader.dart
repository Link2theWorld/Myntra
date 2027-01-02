import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

typedef CoreMessage = Map<String, Object?>;

/// A longer message takes the interface's thread long enough to be seen.
const readElsewhereFrom = 50 * 1024;

final _decoder = utf8.decoder.fuse(json.decoder);

/// Throws a [FormatException] for anything but an object.
CoreMessage readMessage(Uint8List bytes) => switch (_decoder.convert(bytes)) {
  final CoreMessage message => message,
  _ => throw const FormatException('not an object'),
};

/// Reads long messages on a thread of its own, which starts with the first of them and
/// stays until [close]. One at a time: whoever asks waits for the answer.
final class MessageReader {
  Future<_Worker>? _worker;
  bool _isClosed = false;

  Future<CoreMessage> read(Uint8List bytes) async {
    if (_isClosed) {
      throw const ReaderClosed();
    }
    final worker = await (_worker ??= _Worker.start());
    return _isClosed ? throw const ReaderClosed() : worker.read(bytes);
  }

  void close() {
    _isClosed = true;
    _worker?.then((worker) => worker.stop()).ignore();
  }
}

final class ReaderClosed implements Exception {
  const ReaderClosed();
}

final class _Worker {
  _Worker._(this._isolate, this._answers, this._questions) {
    _answers.listen(_onAnswer);
  }

  final Isolate _isolate;
  final ReceivePort _answers;
  final SendPort _questions;
  Completer<CoreMessage>? _asked;

  static Future<_Worker> start() async {
    final ready = ReceivePort();
    final answers = ReceivePort();
    final isolate = await Isolate.spawn(
      _run,
      (ready: ready.sendPort, answers: answers.sendPort),
      onExit: answers.sendPort,
      debugName: 'core messages',
    );
    return _Worker._(isolate, answers, await ready.first as SendPort);
  }

  static void _run(({SendPort ready, SendPort answers}) ports) {
    final questions = RawReceivePort();
    questions.handler = (TransferableTypedData question) {
      try {
        ports.answers.send(readMessage(question.materialize().asUint8List()));
      } on FormatException {
        ports.answers.send('not JSON');
      }
    };
    ports.ready.send(questions.sendPort);
  }

  Future<CoreMessage> read(Uint8List bytes) {
    final asked = _asked = Completer();
    _questions.send(TransferableTypedData.fromList([bytes]));
    return asked.future;
  }

  void _onAnswer(Object? answer) {
    final asked = _asked;
    _asked = null;
    switch (answer) {
      case final CoreMessage message:
        asked?.complete(message);
      case null:
        _answers.close();
        asked?.completeError(const ReaderClosed());
      default:
        asked?.completeError(const FormatException('not an object'));
    }
  }

  void stop() {
    _isolate.kill(priority: Isolate.immediate);
  }
}
