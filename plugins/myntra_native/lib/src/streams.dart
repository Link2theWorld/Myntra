import 'dart:async';
import 'dart:collection';

/// Every listener gets the current value first, and then each change.
final class Latest<T extends Object> {
  Latest([this._value]);

  final _changes = StreamController<T>.broadcast();
  T? _value;

  T? get value => _value;

  late final Stream<T> stream = Stream.multi((listener) {
    final value = _value;
    if (value != null) {
      listener.add(value);
    }
    listener.onCancel = _changes.stream.listen(listener.add).cancel;
  });

  void add(T value) {
    _value = value;
    _changes.add(value);
  }
}

/// Keeps what nobody has listened to yet, and a new listener takes over from the one
/// before.
final class Waiting<T> {
  final _events = Queue<T>();
  MultiStreamController<T>? _listener;

  late final Stream<T> stream = Stream.multi((listener) {
    _listener?.close();
    _listener = listener;
    while (_events.isNotEmpty) {
      listener.add(_events.removeFirst());
    }
    listener.onCancel = () {
      if (identical(_listener, listener)) {
        _listener = null;
      }
    };
  });

  void add(T event) {
    final listener = _listener;
    listener == null ? _events.add(event) : listener.add(event);
  }
}
