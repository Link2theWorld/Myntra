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

/// The same on a thread of its own, which hands over what it has read without a copy.
Future<CoreMessage> readMessageElsewhere(Uint8List bytes) {
  final message = TransferableTypedData.fromList([bytes]);
  return Isolate.run(() => readMessage(message.materialize().asUint8List()));
}
