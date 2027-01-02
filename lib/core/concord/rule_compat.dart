import 'package:fl_clash/common/cidr.dart';

import 'rule_pattern.dart';

const _logic = {'AND', 'OR', 'NOT'};
const _patterns = {
  'DOMAIN-REGEX',
  'PROCESS-NAME',
  'PROCESS-NAME-REGEX',
  'PROCESS-NAME-WILDCARD',
  'PROCESS-PATH',
  'PROCESS-PATH-REGEX',
  'PROCESS-PATH-WILDCARD',
};
const _names = {
  'DOMAIN',
  'DOMAIN-SUFFIX',
  'DOMAIN-KEYWORD',
  'DOMAIN-WILDCARD',
  'GEOSITE',
  'GEOIP',
  'SRC-GEOIP',
  'IN-TYPE',
  'IN-USER',
  'IN-NAME',
  'RULE-SET',
};
const _ranges = {
  'IP-CIDR',
  'IP-CIDR6',
  'IP-SUFFIX',
  'SRC-IP-CIDR',
  'SRC-IP-SUFFIX',
};
const _numbers = {'IP-ASN', 'SRC-IP-ASN', 'UID'};
const _ports = {'DST-PORT', 'SRC-PORT', 'IN-PORT'};
const _largestNumber = 0xffffffff;
const _largestPort = 0xffff;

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
  final rule = _splitHead(head);
  if (rule == null) return null;
  final (:type, :content) = rule;
  if (_logic.contains(type)) {
    final conditions = _conditionsOf(type, content)?.map(concordRuleHead);
    return conditions == null || conditions.contains(null)
        ? null
        : '$type,(${conditions.map((condition) => '($condition)').join(',')})';
  }
  if (!_patterns.contains(type)) {
    return _isPlain(type, content) ? '$type,$content' : null;
  }
  final pattern = switch (type) {
    'PROCESS-NAME' || 'PROCESS-PATH' => '^${RegExp.escape(content)}\$',
    'PROCESS-NAME-WILDCARD' ||
    'PROCESS-PATH-WILDCARD' => '^${_fromWildcard(content)}\$',
    _ => content,
  };
  final subject = type.replaceFirst(RegExp(r'-(?:REGEX|WILDCARD)$'), '');
  return switch (settledPattern(pattern, isForSites: subject == 'DOMAIN')) {
    final settled? when content.isNotEmpty => '$subject-REGEX,(?i)$settled',
    _ => null,
  };
}

/// Whether a rule of any Core could say [head]. One that is broken is no use to
/// keep.
bool isRuleHead(String head) {
  final rule = _splitHead(head);
  if (rule == null || head.contains(RegExp(r'[\r\n]'))) return false;
  final (:type, :content) = rule;
  return switch (type) {
    _ when _logic.contains(type) =>
      _conditionsOf(type, content)?.every(isRuleHead) ?? false,
    _ when _patterns.contains(type) => content.isNotEmpty,
    'UID' || 'DSCP' =>
      content.split('/').every((range) => _isRange(range, _largestNumber)),
    'NETWORK' || 'REMATCH-NAME' => content.isNotEmpty,
    _ => _isPlain(type, content),
  };
}

({String type, String content})? _splitHead(String head) {
  final at = head.indexOf(',');
  return at < 0
      ? null
      : (
          type: head.substring(0, at).trim().toUpperCase(),
          content: head.substring(at + 1).trim(),
        );
}

/// Within another rule, `no-resolve` may follow.
bool _isPlain(String type, String content) {
  final value = content.split(',').first.trim();
  if (value.replaceAll('.', '').isEmpty || !_isBalanced(value)) return false;
  return _names.contains(type) ||
      _ranges.contains(type) && isCidr(value) ||
      _numbers.contains(type) && _numberIn(value, _largestNumber) != null ||
      _ports.contains(type) &&
          value.split('/').every((range) => _isRange(range, _largestPort)) ||
      type == 'NETWORK' && const {'TCP', 'UDP'}.contains(value.toUpperCase());
}

bool _isRange(String text, int largest) {
  final ends = [for (final end in text.split('-')) _numberIn(end, largest)];
  return switch (ends) {
    [int()] => true,
    [final start?, final end?] => start <= end,
    _ => false,
  };
}

int? _numberIn(String text, int largest) {
  final number = RegExp(r'^\d{1,10}$').hasMatch(text.trim())
      ? int.parse(text)
      : null;
  return number != null && number <= largest ? number : null;
}

bool _isBalanced(String text) {
  var depth = 0;
  for (var at = 0; at < text.length && depth >= 0; at++) {
    if (text[at] == '(') depth++;
    if (text[at] == ')') depth--;
  }
  return depth == 0;
}

/// Those of `((…),(…))`, of which `NOT` takes a single one.
List<String>? _conditionsOf(String type, String content) {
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
  return depth == 0 &&
          conditions.isNotEmpty &&
          (type != 'NOT' || conditions.length == 1)
      ? conditions
      : null;
}
