import 'dart:math' as math;

const punycodePrefix = 'xn--';

/// Everything below is written as it is.
const firstEncodedRune = 128;

const _base = 36;
const _maxThreshold = 26;
const _initialBias = 72;

int _threshold(int position, int bias) =>
    (position - bias).clamp(1, _maxThreshold);

int _adapt(int delta, int count, {required bool first}) {
  var rest = first ? delta ~/ 700 : delta ~/ 2;
  rest += rest ~/ count;
  var bias = 0;
  while (rest > (_base - 1) * _maxThreshold ~/ 2) {
    rest ~/= _base - 1;
    bias += _base;
  }
  return bias + _base * rest ~/ (rest + 38);
}

int _digitOf(int value) => value < 26 ? 0x61 + value : 0x30 + value - 26;

/// RFC 3492, without the `xn--`.
String punycodeEncode(String label) {
  final runes = label.runes.toList();
  final basic = [
    for (final rune in runes)
      if (rune < firstEncodedRune) rune,
  ];
  final out = [...basic, if (basic.isNotEmpty) 0x2D];
  var next = firstEncodedRune;
  var delta = 0;
  var bias = _initialBias;
  var handled = basic.length;
  while (handled < runes.length) {
    final lowest = runes.where((rune) => rune >= next).reduce(math.min);
    delta += (lowest - next) * (handled + 1);
    next = lowest;
    for (final rune in runes) {
      if (rune < next) {
        delta++;
      }
      if (rune != next) {
        continue;
      }
      var rest = delta;
      for (var position = _base; ; position += _base) {
        final threshold = _threshold(position, bias);
        if (rest < threshold) {
          break;
        }
        rest -= threshold;
        out.add(_digitOf(threshold + rest % (_base - threshold)));
        rest ~/= _base - threshold;
      }
      out.add(_digitOf(rest));
      bias = _adapt(delta, handled + 1, first: handled == basic.length);
      delta = 0;
      handled++;
    }
    delta++;
    next++;
  }
  return String.fromCharCodes(out);
}

/// Null for a [code] that is no punycode.
String? punycodeDecode(String code) {
  final split = code.lastIndexOf('-');
  final runes = code.substring(0, math.max(split, 0)).runes.toList();
  final digits = [
    for (final unit in code.substring(split + 1).codeUnits)
      int.tryParse(String.fromCharCode(unit), radix: _base) ?? -1,
  ];
  var next = firstEncodedRune;
  var index = 0;
  var bias = _initialBias;
  var at = 0;
  while (at < digits.length) {
    final before = index;
    var weight = 1;
    for (var position = _base; ; position += _base) {
      if (at == digits.length || digits[at] < 0 || index > 0x7FFFFFFF) {
        return null;
      }
      final value = (digits[at++] + 26) % _base;
      index += value * weight;
      final threshold = _threshold(position, bias);
      if (value < threshold) {
        break;
      }
      weight *= _base - threshold;
    }
    final count = runes.length + 1;
    bias = _adapt(index - before, count, first: before == 0);
    next += index ~/ count;
    if (next > 0x10FFFF || (next >= 0xD800 && next <= 0xDFFF)) {
      return null;
    }
    index %= count;
    runes.insert(index++, next);
  }
  return String.fromCharCodes(runes);
}

/// [domain] in the letters it was registered in.
String domainText(String domain) => [
  for (final label in domain.split('.'))
    label.startsWith(punycodePrefix)
        ? punycodeDecode(label.substring(punycodePrefix.length)) ?? label
        : label,
].join('.');

/// [text] with the full-width letters and dots of a Chinese or Japanese
/// keyboard as the ones a domain is written in.
String halfWidth(String text) => String.fromCharCodes([
  for (final rune in text.trim().runes)
    switch (rune) {
      0x3002 || 0xFF61 => 0x2E,
      >= 0xFF01 && <= 0xFF5E => rune - 0xFEE0,
      _ => rune,
    },
]);
