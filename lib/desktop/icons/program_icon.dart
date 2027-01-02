import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

import 'app_icon_shelf.dart';

/// The icon of a program. Its square is there from the start, and nothing around it
/// moves when the icon comes.
class ProgramIcon extends StatefulWidget {
  const ProgramIcon({
    required this.shelf,
    required this.program,
    required this.extent,
    required this.standIn,
    this.pid,
    this.showsGeneral = true,
    super.key,
  });

  final AppIconShelf shelf;
  final String program;
  final int? pid;
  final double extent;

  /// What is shown for a program that has no icon, or none that can be read.
  final WidgetBuilder standIn;

  /// False to have the stand-in also where the system has only the icon for programs in
  /// general.
  final bool showsGeneral;

  @override
  State<ProgramIcon> createState() => _ProgramIconState();
}

class _ProgramIconState extends State<ProgramIcon> {
  AppIcon? _icon;
  bool _hasFailed = false;
  int _questions = 0;

  /// A file that was gone is asked for once more, and not again and again.
  String? _lost;
  int _readings = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(ProgramIcon old) {
    super.didUpdateWidget(old);
    if (widget.shelf != old.shelf ||
        widget.program != old.program ||
        widget.pid != old.pid) {
      _start();
    }
  }

  void _start() {
    _icon = widget.shelf.known(widget.program, pid: widget.pid);
    _hasFailed = false;
    _lost = null;
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final question = ++_questions;
    AppIcon? icon;
    try {
      icon = await widget.shelf.find(widget.program, pid: widget.pid);
    } on NativeFailure {
      // The system side has written down why.
    }
    final hasFailed = icon == null;
    if (mounted &&
        question == _questions &&
        (hasFailed != _hasFailed || icon != _icon)) {
      setState(() {
        _icon = icon ?? _icon;
        _hasFailed = hasFailed;
      });
    }
  }

  void _lose(String file) {
    if (_lost == file) {
      return;
    }
    _lost = file;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await FileImage(File(file)).evict();
      if (mounted && _icon?.file == file) {
        widget.shelf.forget(widget.program, pid: widget.pid);
        await _ask();
        if (mounted) {
          setState(() => _readings++);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.extent,
    child: switch (_icon) {
      null => _hasFailed ? widget.standIn(context) : null,
      (kind: AppIconKind.generic, file: _) when !widget.showsGeneral =>
        widget.standIn(context),
      (kind: _, file: final file?) => Image.file(
        File(file),
        key: ValueKey(_readings),
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (context, _, _) {
          _lose(file);
          return widget.standIn(context);
        },
      ),
      _ => widget.standIn(context),
    },
  );
}
