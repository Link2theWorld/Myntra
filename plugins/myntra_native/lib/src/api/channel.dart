import 'dart:typed_data';

import 'common.dart';

enum SendOutcome { accepted, busy, tooLarge, closed }

abstract interface class CoreChannels {
  Future<CoreChannel> open();
}

abstract interface class CoreChannel {
  String get address;

  String get secret;

  /// Once starting the core has come back. The ten seconds it has begin here.
  void coreStarted({int? pid});

  /// Completes with the process that passed every check, and fails when the channel
  /// closes before one did.
  Future<int?> get connected;

  /// Waits for its one listener.
  Stream<Uint8List> get messages;

  /// The system side reads on only as far as this has come.
  void consumed(int bytes);

  /// After the last message, and without a failure when the other side hung up.
  Future<NativeFailure?> get closed;

  /// Takes it or says why not, and never waits. Nothing is taken before the core is
  /// [connected]. What is [urgent] still fits when the rest is [SendOutcome.busy].
  SendOutcome send(Uint8List message, {bool urgent = false});

  /// The core has been hung up on when this comes back, whatever was on its way, and
  /// [messages] end like after a core that hung up.
  Future<void> close();
}
