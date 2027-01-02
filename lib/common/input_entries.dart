import 'package:fl_clash/enum/enum.dart';

import 'string.dart';

enum InputIssueKind { valueTooLong, invalidUrl, invalidValue }

class InputIssue {
  final int line;
  final String raw;
  final InputIssueKind kind;

  const InputIssue({required this.line, required this.raw, required this.kind});

  @override
  bool operator ==(Object other) =>
      other is InputIssue &&
      other.line == line &&
      other.raw == raw &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(line, raw, kind);

  @override
  String toString() => 'InputIssue(line: $line, raw: $raw, kind: $kind)';
}

class ParsedInput<T> {
  final List<T> entries;
  final List<InputIssue> issues;

  const ParsedInput({required this.entries, required this.issues});

  bool get isValid => issues.isEmpty;
}

final _lineSeparator = RegExp(r'\r?\n');
final _listSeparator = RegExp(r'[,，]');
final _urlToken = RegExp(r'''"[^"]*"|'[^']*'|\S+''');
final _ruleTypes = {for (final action in RuleAction.values) action.value};

/// fake-ip-filter in rule mode takes whole rules such as
/// `DOMAIN-SUFFIX,lan,real-ip`, so their commas never split a line.
bool _isRule(String value) {
  final comma = value.indexOf(',');
  return comma > 0 &&
      _ruleTypes.contains(value.substring(0, comma).trim().toUpperCase());
}

/// Lines copied out of a YAML sequence keep their `- ` marker and quotes.
String _stripLineMarkup(String line) {
  var value = line.trim();
  if (value.startsWith('- ')) {
    value = value.substring(2).trim();
  }
  if (value.endsWith(',')) {
    value = value.substring(0, value.length - 1).trim();
  }
  return value;
}

String _unquote(String value) {
  if (value.length < 2) {
    return value;
  }
  final first = value[0];
  if ((first == '"' || first == "'") && value.endsWith(first)) {
    return value.substring(1, value.length - 1).trim();
  }
  return value;
}

ParsedInput<String> parseListInput(
  String text, {
  int? maxLength,
  bool Function(String value)? isValid,
}) {
  final entries = <String>[];
  final issues = <InputIssue>[];
  final seen = <String>{};
  final lines = text.split(_lineSeparator);
  for (var index = 0; index < lines.length; index++) {
    final line = _stripLineMarkup(lines[index]);
    final whole = _unquote(line);
    final values = _isRule(whole) ? [whole] : line.split(_listSeparator);
    for (final raw in values) {
      final value = _unquote(raw.trim());
      if (value.isEmpty) {
        continue;
      }
      if (maxLength != null && value.length > maxLength) {
        issues.add(
          InputIssue(
            line: index + 1,
            raw: value,
            kind: InputIssueKind.valueTooLong,
          ),
        );
        continue;
      }
      if (isValid != null && !isValid(value)) {
        issues.add(
          InputIssue(
            line: index + 1,
            raw: value,
            kind: InputIssueKind.invalidValue,
          ),
        );
        continue;
      }
      if (!seen.add(value)) {
        continue;
      }
      entries.add(value);
    }
  }
  return ParsedInput(entries: entries, issues: issues);
}

/// A share link can have a name with spaces, even inside a quoted YAML item.
ParsedInput<String> parseUrlInput(
  String text, {
  required bool Function(String url) isValid,
}) {
  final entries = <String>[];
  final issues = <InputIssue>[];
  final seen = <String>{};
  final lines = text.split(_lineSeparator);
  for (var index = 0; index < lines.length; index++) {
    final line = _stripLineMarkup(lines[index]);
    final urls = line.isShareLink
        ? [line]
        : _urlToken.allMatches(line).map((match) => match[0]!);
    for (final raw in urls) {
      final url = _unquote(raw);
      if (url.isEmpty) {
        continue;
      }
      if (!isValid(url)) {
        issues.add(
          InputIssue(
            line: index + 1,
            raw: url,
            kind: InputIssueKind.invalidUrl,
          ),
        );
        continue;
      }
      if (!seen.add(url)) {
        continue;
      }
      entries.add(url);
    }
  }
  return ParsedInput(entries: entries, issues: issues);
}
