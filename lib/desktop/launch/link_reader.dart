import 'dart:async';

import 'package:fl_clash/desktop/launch/link_request.dart';
import 'package:myntra_native/myntra_native.dart';

/// Takes the links one after the other, from the first picture on.
final class LinkReader {
  final bool _hasPanel;
  final Future<void> Function(LinkRequest request) _onRequest;
  final void Function(Object error, StackTrace trace) _onError;
  final _open = <Uri>{};
  late final StreamSubscription<IncomingLink> _links;
  Future<void> _turn = Future.value();
  bool _isClosed = false;

  /// A link counts as done when [onRequest] completes. One it fails on stays for the
  /// next reader, or until the same link is opened again.
  LinkReader({
    required LaunchControl launch,
    required bool hasPanel,
    required Future<void> Function(LinkRequest request) onRequest,
    required void Function(Object error, StackTrace trace) onError,
  }) : _hasPanel = hasPanel,
       _onRequest = onRequest,
       _onError = onError {
    _links = launch.links.listen(_take);
  }

  /// The first step on the way out: Windows then lets a start wait for the end of this
  /// Myntra instead of handing its links to it.
  Future<void> close() {
    _isClosed = true;
    return _links.cancel();
  }

  void _take(IncomingLink link) {
    final request = readLinkRequest(link.uri, hasPanel: _hasPanel);
    if (request == null) {
      link.accept();
    } else if (_open.add(link.uri)) {
      _turn = _turn.then((_) => _answer(link, request));
    }
  }

  Future<void> _answer(IncomingLink link, LinkRequest request) async {
    try {
      if (!_isClosed) {
        await _onRequest(request);
        link.accept();
      }
    } on Object catch (error, trace) {
      _onError(error, trace);
    } finally {
      _open.remove(link.uri);
    }
  }
}
