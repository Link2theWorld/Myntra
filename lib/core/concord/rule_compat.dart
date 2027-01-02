const _logic = {'AND', 'OR', 'NOT'};
const _plain = {
  'DOMAIN',
  'DOMAIN-SUFFIX',
  'DOMAIN-KEYWORD',
  'DOMAIN-WILDCARD',
  'GEOSITE',
  'IP-CIDR',
  'IP-CIDR6',
  'IP-SUFFIX',
  'IP-ASN',
  'GEOIP',
  'SRC-GEOIP',
  'SRC-IP-ASN',
  'SRC-IP-CIDR',
  'SRC-IP-SUFFIX',
  'DST-PORT',
  'SRC-PORT',
  'IN-PORT',
  'IN-TYPE',
  'IN-USER',
  'IN-NAME',
  'UID',
  'RULE-SET',
};

/// What the name of a program any of [patterns] fits looks like, `*` being any
/// text.
String concordProgramPattern(Iterable<String> patterns) =>
    '^(?:${patterns.map(_fromWildcard).join('|')})\$';

/// The Core tells programs apart by their case, and a Mac says `Google Chrome`.
String concordProgramsNamed(Iterable<String> patterns) =>
    'PROCESS-NAME-REGEX,(?i)${concordProgramPattern(patterns)}';

String _fromWildcard(String pattern) => pattern
    .split('*')
    .map((part) => part.split('?').map(RegExp.escape).join('.'))
    .join('.*');

/// The type and the content of a rule, as the Core has to be given them to go
/// by them like the one before it. Null for what it has no word for, over which
/// it would refuse the whole profile.
String? concordRuleHead(String head) {
  final at = head.indexOf(',');
  if (at < 0) return null;
  final type = head.substring(0, at).trim().toUpperCase();
  final content = head.substring(at + 1).trim();
  if (_logic.contains(type)) {
    final conditions = _conditionsOf(content)?.map(concordRuleHead).toList();
    return conditions == null || conditions.contains(null)
        ? null
        : '$type,(${conditions.map((condition) => '($condition)').join(',')})';
  }
  final pattern = switch (type) {
    'PROCESS-NAME' || 'PROCESS-PATH' => '^${RegExp.escape(content)}\$',
    'PROCESS-NAME-WILDCARD' ||
    'PROCESS-PATH-WILDCARD' => '^${_fromWildcard(content)}\$',
    'PROCESS-NAME-REGEX' || 'PROCESS-PATH-REGEX' || 'DOMAIN-REGEX' => content,
    _ => null,
  };
  if (pattern != null) {
    final subject = type.replaceFirst(RegExp(r'-(?:REGEX|WILDCARD)$'), '');
    return switch (_settledPattern(pattern)) {
      final settled? => '$subject-REGEX,(?i)$settled',
      null => null,
    };
  }
  final isKnown = type == 'NETWORK'
      ? const {'TCP', 'UDP'}.contains(content.toUpperCase())
      : _plain.contains(type);
  return isKnown ? '$type,$content' : null;
}

/// Those of `((…),(…))`.
List<String>? _conditionsOf(String content) {
  final conditions = <String>[];
  var depth = 0;
  var start = 0;
  for (var at = 0; at < content.length; at++) {
    if (content[at] == '(') {
      depth++;
      if (depth == 2) start = at + 1;
    } else if (content[at] == ')') {
      if (depth == 2) conditions.add(content.substring(start, at));
      depth--;
    }
  }
  return depth == 0 && conditions.isNotEmpty ? conditions : null;
}

final _patternToken = RegExp(
  r'\\(?:[xu]\{[^}]*\}|x[\da-fA-F]{2}|u[\da-fA-F]{4}|[pP]\{[^}]*\}|.)|'
  r'\[\^?\]?(?:\\.|[^\]\\])*\]|'
  r'\{(\d+),(\d*)\}[?+]?|'
  r'\{\d+\}|'
  r'\((?:\?(?:P?<[A-Za-z]\w*>|[imsx-]*[:)]))?|'
  r'.',
);
final _lookingBack = RegExp(r'^\\[1-9kGZ]');
final _spelling = RegExp(r'\\[,()]|\\.|[,()]');

/// [pattern] with the same matches but without commas, at which the Core cuts a
/// rule, and without parentheses that stand for themselves, by which it finds
/// the end of a condition. Null for one that looks around or back.
String? _settledPattern(String pattern) {
  String spelled(String text) => text.replaceAllMapped(_spelling, (match) {
    final mark = match[0]!.substring(match[0]!.length - 1);
    return ',()'.contains(mark)
        ? '\\x${mark.codeUnitAt(0).toRadixString(16)}'
        : match[0]!;
  });
  final pieces = <String>[];
  final opened = <int>[];
  for (final token in _patternToken.allMatches(pattern)) {
    final text = token[0]!;
    if (token[1] case final least?) {
      if (pieces.isEmpty) return null;
      final piece = '(?:${pieces.removeLast()})';
      final from = int.parse(least);
      final more = token[2]!.isEmpty ? null : int.parse(token[2]!) - from;
      if (more != null && more < 0) return null;
      pieces.add(
        '(?:$piece{$from}${more == null ? '$piece*' : '(?:$piece?){$more}'})',
      );
    } else if (text.startsWith('(')) {
      if (text == '(' && pattern.startsWith('?', token.end)) return null;
      if (!text.endsWith(')')) opened.add(pieces.length);
      pieces.add(text.contains('<') ? '(' : text);
    } else if (text == ')') {
      if (opened.isEmpty) return null;
      final start = opened.removeLast();
      final group = '${pieces.sublist(start).join()})';
      pieces
        ..removeRange(start, pieces.length)
        ..add(group);
    } else if (text == '{') {
      pieces.add(r'\{');
    } else if (pieces.isNotEmpty &&
        (const {'*', '+', '?'}.contains(text) || text.startsWith('{'))) {
      pieces.last += text;
    } else if (_lookingBack.hasMatch(text)) {
      return null;
    } else {
      pieces.add(spelled(text));
    }
  }
  return opened.isEmpty ? pieces.join() : null;
}
