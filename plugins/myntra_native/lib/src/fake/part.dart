import '../api/common.dart';

/// What the pretended parts have in common: a test reads what was asked of them, and
/// makes the next answer late or a failure.
abstract class FakePart {
  final List<String> calls = [];
  Duration delay = Duration.zero;
  NativeFailure? _failure;

  void failNext([
    NativeFailure failure = const NativeFailure(FailureKind.other, 'fake.told'),
  ]) => _failure = failure;

  Future<T> act<T>(String call, T Function() work) async {
    calls.add(call);
    final failure = _failure;
    _failure = null;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    if (failure != null) {
      throw failure;
    }
    return work();
  }
}
