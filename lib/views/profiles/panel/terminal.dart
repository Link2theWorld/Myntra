import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm2/xterm.dart';

/// One shell of a server, carried by the panel's terminal WebSocket. The
/// socket's close is also what makes the panel end the shell.
class PanelTerminalView extends ConsumerStatefulWidget {
  const PanelTerminalView({
    super.key,
    required this.serverId,
    this.command = '',
  });

  final String serverId;
  final String command;

  @override
  ConsumerState<PanelTerminalView> createState() => _PanelTerminalViewState();
}

class _PanelTerminalViewState extends ConsumerState<PanelTerminalView> {
  late final Terminal _terminal;
  WebSocket? _socket;
  StreamSubscription<Object?>? _subscription;
  final _pendingInput = StringBuffer();
  final _pendingOutput = <int>[];
  var _connected = false;
  var _ended = false;
  var _cols = 80;
  var _rows = 24;

  @override
  void initState() {
    super.initState();
    _terminal = Terminal(
      maxLines: 5000,
      onOutput: _sendInput,
      onResize: _resized,
    );
    unawaited(_connect());
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel() ?? Future.value());
    unawaited(_socket?.close() ?? Future.value());
    super.dispose();
  }

  void _sendInput(String data) {
    final socket = _socket;
    if (!_connected || socket == null) {
      _pendingInput.write(data);
      return;
    }
    socket.add(utf8.encode(data));
  }

  void _resized(int cols, int rows, int pixelWidth, int pixelHeight) {
    _cols = cols;
    _rows = rows;
    if (!_connected) {
      return;
    }
    _socket?.add(jsonEncode({'type': 'resize', 'cols': cols, 'rows': rows}));
  }

  Future<void> _connect() async {
    try {
      final api = await ref.read(panelApiProvider(widget.serverId).future);
      final socket = await api.terminal(
        command: widget.command,
        cols: _cols,
        rows: _rows,
      );
      if (!mounted) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      _connected = true;
      if (_pendingInput.isNotEmpty) {
        socket.add(utf8.encode(_pendingInput.toString()));
        _pendingInput.clear();
      }
      _subscription = socket.listen(
        _received,
        onError: (Object error) =>
            _closed(userFacingErrorMessage(error, context.appLocalizations)),
        onDone: () {
          if (!_ended) {
            _closed(context.appLocalizations.panelTerminalClosed);
          }
        },
      );
    } catch (error) {
      if (mounted) {
        _closed(userFacingErrorMessage(error, context.appLocalizations));
      }
    }
  }

  void _received(Object? event) {
    if (event is String) {
      try {
        final control = jsonDecode(event);
        if (control case {'type': 'exit', 'code': final code}) {
          _ended = true;
          _terminal.write(
            '\r\n\x1b[2m${context.appLocalizations.panelTerminalExited(code is int ? code : -1)}\x1b[0m\r\n',
          );
          return;
        }
      } on FormatException {
        // A control message the panel does not recognize is not terminal output.
        return;
      }
      return;
    }
    if (event is! List<int>) {
      return;
    }
    _pendingOutput.addAll(event);
    var take = _pendingOutput.length;
    String decoded = '';
    while (take > 0) {
      try {
        decoded = utf8.decode(_pendingOutput.sublist(0, take));
        break;
      } on FormatException {
        take--;
      }
    }
    if (take == 0) {
      if (_pendingOutput.length > 8) {
        _pendingOutput.clear();
      }
      return;
    }
    _pendingOutput.removeRange(0, take);
    _terminal.write(decoded);
  }

  void _closed(String message) {
    if (_ended) {
      return;
    }
    _ended = true;
    _terminal.write('\r\n\x1b[31m$message\x1b[0m\r\n');
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: TerminalThemes.defaultTheme.background,
      child: TerminalView(
        _terminal,
        theme: TerminalThemes.defaultTheme,
        padding: const EdgeInsets.all(8),
        autofocus: true,
      ),
    );
  }
}
