import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const fontLicensesAsset = 'assets/fonts/LICENSE.md';

/// Myntra's own packages, which the build collects along with the rest.
const _ownPackages = {'fl_clash', 'rust_api', 'myntra_native'};

/// The licenses one font or component comes under, as their authors wrote them.
@immutable
class LicenseNotice {
  final String name;
  final List<String> texts;

  const LicenseNotice({required this.name, required this.texts});

  String get fullText => texts.join('\n\n${'-' * 60}\n\n');

  List<LicenseBlock> readBlocks() => [
    for (final text in texts)
      for (final (index, block) in _readText(text).indexed)
        index == 0 ? block._asOpening() : block,
  ];
}

/// A run of words that wraps to the page it is shown on.
@immutable
class LicenseBlock {
  final String text;
  final int level;
  final bool isCentered;

  /// Whether it is the first of a license.
  final bool isOpening;

  const LicenseBlock(
    this.text, {
    this.level = 0,
    this.isCentered = false,
    this.isOpening = false,
  });

  LicenseBlock _asOpening() =>
      LicenseBlock(text, level: level, isCentered: isCentered, isOpening: true);
}

Future<List<LicenseNotice>> loadFontNotices() async => parseLicenseSections(
  await rootBundle.loadString(fontLicensesAsset, cache: false),
);

/// One notice per second-level heading, in the order of the file.
List<LicenseNotice> parseLicenseSections(String markdown) {
  final sections = <(String, List<String>)>[];
  for (final line in LineSplitter.split(markdown)) {
    if (line.startsWith('## ')) {
      sections.add((line.substring(3).trim(), []));
    } else if (sections.isNotEmpty && !line.startsWith('```')) {
      sections.last.$2.add(line);
    }
  }
  return [
    for (final (name, lines) in sections)
      LicenseNotice(name: name, texts: [lines.join('\n').trim()]),
  ];
}

/// What the build collected from Flutter, its engine and every Dart package,
/// by component.
Future<List<LicenseNotice>> loadComponentNotices() async {
  final texts = <String, List<String>>{};
  await for (final entry in LicenseRegistry.licenses) {
    final text = entry is LicenseEntryWithLineBreaks
        ? entry.text
        : entry.paragraphs.map((paragraph) => paragraph.text).join('\n\n');
    for (final package in entry.packages) {
      if (!_ownPackages.contains(package)) {
        (texts[package] ??= []).add(text);
      }
    }
  }
  return [
    for (final MapEntry(key: name, value: texts) in texts.entries)
      LicenseNotice(name: name, texts: texts),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

typedef _Line = ({String words, int indent, int end});

const _proseWidth = 120;
const _centeredIndent = 12;
const _indentPerLevel = 4;
const _maxLevel = 3;
const _rulerLength = 3;

const _commentEdges = {'*', '/*', '*/'};
final _comment = RegExp(r'^\s*(?://+|#+)(?=\s|$)');
final _item = RegExp(r'^(?:[-*•]|\(?(?:\d{1,2}|[a-zA-Z])[.)])\s');
final _copyright = RegExp(r'^(?:Copyright\s+(?:\([cC]\)|©|\d)|©)');

_Line _readLine(String source) {
  var line = source.replaceAll('\t', '    ').trimRight();
  var words = line.trimLeft();
  if (words.startsWith('/') || words.startsWith('#')) {
    line = line.replaceFirst(_comment, '');
    words = line.trimLeft();
  }
  if (_commentEdges.contains(words)) {
    words = '';
  } else if (words.startsWith('*') && words.endsWith('*')) {
    line = words.substring(1, words.length - 1).trimRight();
    words = line.trimLeft();
  }
  return (words: words, indent: line.length - words.length, end: line.length);
}

List<LicenseBlock> _readText(String text) {
  final blocks = <LicenseBlock>[];
  final run = <_Line>[];
  for (final source in LineSplitter.split(text)) {
    final line = _readLine(source);
    if (line.words.isNotEmpty) {
      run.add(line);
    } else if (run.isNotEmpty) {
      _readRun(run, blocks);
      run.clear();
    }
  }
  if (run.isNotEmpty) {
    _readRun(run, blocks);
  }
  return _withoutSharedIndent(blocks);
}

List<LicenseBlock> _withoutSharedIndent(List<LicenseBlock> blocks) {
  final shared = blocks
      .where((block) => !block.isCentered)
      .fold(_maxLevel, (level, block) => math.min(level, block.level));
  if (shared == 0) {
    return blocks;
  }
  return [
    for (final block in blocks)
      if (block.isCentered)
        block
      else
        LicenseBlock(block.text, level: block.level - shared),
  ];
}

/// Joins back what was broken only to fit a column: a line goes on from the one
/// before unless its first word would have fit there.
void _readRun(List<_Line> lines, List<LicenseBlock> blocks) {
  final width = lines.fold(0, (width, line) => math.max(width, line.end));
  final isCentered = lines.every((line) => line.indent >= _centeredIndent);
  final words = StringBuffer();
  var indent = lines.first.indent;

  void close() {
    final text = _withoutRulers(words.toString());
    words.clear();
    if (text.isNotEmpty) {
      blocks.add(
        LicenseBlock(
          text,
          level: isCentered
              ? 0
              : math.min((indent + 1) ~/ _indentPerLevel, _maxLevel),
          isCentered: isCentered,
        ),
      );
    }
  }

  bool opensBlock(_Line line, _Line previous) {
    if (isCentered ||
        width > _proseWidth ||
        _item.hasMatch(line.words) ||
        _copyright.hasMatch(line.words)) {
      return true;
    }
    final space = line.words.indexOf(' ');
    final firstWord = space == -1 ? line.words.length : space;
    return previous.end + 1 + firstWord <= width * 3 ~/ 4;
  }

  for (final (index, line) in lines.indexed) {
    if (index > 0) {
      if (opensBlock(line, lines[index - 1])) {
        close();
        indent = line.indent;
      } else {
        words.write(' ');
      }
    }
    words.write(line.words);
  }
  close();
}

bool _isRuler(String text, int index) => '-=*_ '.contains(text[index]);

String _withoutRulers(String text) {
  var start = 0;
  while (start < text.length && _isRuler(text, start)) {
    start++;
  }
  var end = text.length;
  while (end > start && _isRuler(text, end - 1)) {
    end--;
  }
  return text
      .substring(
        start >= _rulerLength ? start : 0,
        text.length - end >= _rulerLength ? end : text.length,
      )
      .trim();
}
