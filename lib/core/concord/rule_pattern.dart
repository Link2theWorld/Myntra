import 'dart:math';

/// [pattern] with the same matches as the Core takes it: without commas, at
/// which it cuts a rule, and without parentheses that stand for themselves, by
/// which it finds the end of a condition. Null for one it has no way to write,
/// over which it would refuse the whole profile. It takes longer ones for sites
/// than for programs.
String? settledPattern(String pattern, {required bool isForSites}) {
  try {
    return _PatternReader(pattern, isForSites ? 16000 : 4000).read();
  } on FormatException {
    return null;
  }
}

typedef _Piece = ({String text, int size, bool repeats});

final _flags = RegExp(r'\(\?((?:[ims]*-)?[ims]+)([:)])');
final _groupName = RegExp(r'\(\?P?<[A-Za-z]\w*>');
final _count = RegExp(r'\{(\d+)(?:(,)(\d*))?\}');
final _hex = RegExp(
  r'\\(?:x([\da-fA-F]{2})|x\{([\da-fA-F]{1,6})\}|u([\da-fA-F]{4})|'
  r'u\{([\da-fA-F]{1,6})\})',
);
final _posix = RegExp(r'\[:\^?([a-z]+):\]');
final _unwritable = RegExp(r'[,()\x00-\x1f\x7f]');

const _posixNames = {
  ...{'alnum', 'alpha', 'ascii', 'blank', 'cntrl', 'digit', 'graph', 'lower'},
  ...{'print', 'punct', 'space', 'upper', 'word', 'xdigit'},
};

class _PatternReader {
  _PatternReader(this._text, this._largest);

  static const _deepest = 40;

  final String _text;
  final int _largest;
  var _at = 0;
  var _depth = 0;

  String read() {
    final all = _choices();
    return _at == _text.length ? all.text : _fail('a loose parenthesis');
  }

  _Piece _choices() {
    if (++_depth > _deepest) _fail('too deep');
    final branches = [_branch()];
    while (_take('|')) {
      branches.add(_branch());
    }
    _depth--;
    return _joined(branches, '|');
  }

  _Piece _branch() {
    final pieces = <_Piece>[];
    while (_at < _text.length && !_isNext('|') && !_isNext(')')) {
      pieces.add(_repeated(_atom()));
    }
    return _joined(pieces, '');
  }

  _Piece _joined(List<_Piece> pieces, String between) => _sized(
    pieces.map((piece) => piece.text).join(between),
    pieces.fold(0, (size, piece) => size + piece.size),
  );

  /// How much a count inflates it, at which the Core has a limit too.
  _Piece _sized(String text, int size, {bool repeats = true}) => size > _largest
      ? _fail('too large')
      : (text: text, size: size, repeats: repeats);

  /// The greed of a count makes no difference to whether there is a match.
  _Piece _repeated(_Piece piece) {
    final next = _at < _text.length ? _text[_at] : '';
    final count = _count.matchAsPrefix(_text, _at);
    final isPlain = next.isNotEmpty && '*+?'.contains(next);
    if (!isPlain && count == null) return piece;
    if (!piece.repeats) _fail('nothing to repeat');
    _at += count?[0]!.length ?? 1;
    if (_isNext('?') || _isNext('+')) _at++;
    if (_isRepeat) _fail('counted twice');
    return count == null
        ? _sized('${piece.text}$next', piece.size)
        : _counted(piece, count);
  }

  _Piece _counted(_Piece piece, Match count) {
    final least = _numberOf(count[1]!);
    if (count[2] == null) {
      return _sized('${piece.text}{$least}', piece.size * max(least, 1));
    }
    final once = '(?:${piece.text})';
    if (count[3]!.isEmpty) {
      return _sized('(?:$once{$least}$once*)', piece.size * max(least, 1));
    }
    final most = _numberOf(count[3]!);
    final more = most - least;
    return more < 0
        ? _fail('counts down')
        : _sized(
            '(?:$once{$least}(?:$once?){$more})',
            piece.size * max(most, 1),
          );
  }

  bool get _isRepeat =>
      _count.matchAsPrefix(_text, _at) != null ||
      '*+?'.contains(_at < _text.length ? _text[_at] : ' ');

  int _numberOf(String digits) =>
      digits.length > 4 ? _fail('too often') : int.parse(digits);

  _Piece _atom() {
    final next = _text[_at];
    if (next == '(') return _group();
    if (next == '[') return _class();
    if (next == r'\') return _escape();
    if (_isRepeat) _fail('nothing to repeat');
    final rune = _rune();
    return _sized(
      _literal(rune, marked: '{}]'),
      2,
      repeats: rune != '^' && rune != r'$',
    );
  }

  _Piece _group() {
    final flags = _flags.matchAsPrefix(_text, _at);
    if (flags != null) {
      final letters = flags[1]!.replaceFirst('-', '');
      if (letters.split('').toSet().length < letters.length) _fail('flags');
      _at = flags.end;
      if (flags[2] == ')') return _sized(flags[0]!, 0, repeats: false);
      return _closed(flags[0]!);
    }
    if (_groupName.matchAsPrefix(_text, _at) case final name?) {
      _at = name.end;
      return _closed('(');
    }
    final opening = _text.startsWith('(?:', _at) ? '(?:' : '(';
    _at += opening.length;
    return _isNext('?') ? _fail('looks around') : _closed(opening);
  }

  _Piece _closed(String opening) {
    final inside = _choices();
    if (!_take(')')) _fail('left open');
    return _sized('$opening${inside.text})', inside.size + 1);
  }

  _Piece _escape() {
    if (_hexAt() case final rune?) return _sized(_literal(rune), 1);
    final (marked, letter) = _marked();
    if (!marked) return _sized(_literal(letter), 1);
    return switch (letter) {
      'b' || 'B' || 'A' || 'z' => _sized('\\$letter', 1, repeats: false),
      _ => _sized(_shorthand(letter), _sizeOfKind(letter)),
    };
  }

  /// The character after a backslash, and whether the two mean something else.
  (bool, String) _marked() {
    _at++;
    if (_at == _text.length) _fail('ends in a backslash');
    final letter = _rune();
    return (RegExp('^[A-Za-z0-9]\$').hasMatch(letter), letter);
  }

  /// How much of what the Core takes the characters of every script fill.
  int _sizeOfKind(String letter) => switch (letter) {
    'w' || 'W' => 100,
    'D' || 'S' => 25,
    _ => 10,
  };

  String _shorthand(String letter) => 'dDsSwWntrfva'.contains(letter)
      ? '\\$letter'
      : _fail('\\$letter means nothing to the Core');

  String? _hexAt() {
    final hex = _hex.matchAsPrefix(_text, _at);
    if (hex == null) return null;
    _at = hex.end;
    final digits = hex[1] ?? hex[2] ?? hex[3] ?? hex[4]!;
    final code = int.parse(digits, radix: 16);
    return code > 0x10ffff || code >= 0xd800 && code < 0xe000
        ? _fail('no character')
        : String.fromCharCode(code);
  }

  /// One of `[…]`, where the Core also reads a set within a set.
  _Piece _class() {
    _at++;
    final isNegated = _take('^');
    final members = <String>[];
    var size = 3;
    ({String text, int code})? from;
    void settle() {
      if (from case final single?) members.add(single.text);
      from = null;
    }

    for (var isFirst = true; isFirst || !_isNext(']'); isFirst = false) {
      if (_at == _text.length) _fail('left open');
      if (_posix.matchAsPrefix(_text, _at) case final posix?
          when _posixNames.contains(posix[1])) {
        _at = posix.end;
        settle();
        members.add(posix[0]!);
        continue;
      }
      if (from != null && _isNext('-') && !_text.startsWith('-]', _at)) {
        _at++;
        final (:text, :code) = _member();
        final start = from!;
        if (code == null || code < start.code) _fail('a range that goes back');
        members.add('${start.text}-$text');
        from = null;
        continue;
      }
      final (:text, :code) = _member();
      settle();
      if (code == null) {
        members.add(text);
        size += _sizeOfKind(text[1]);
      } else {
        from = (text: text, code: code);
      }
    }
    _at++;
    settle();
    return _sized('[${isNegated ? '^' : ''}${members.join()}]', size);
  }

  /// A character of a class, or a kind of them, which has no [code].
  ({String text, int? code}) _member() {
    if (_at == _text.length) _fail('left open');
    if (_hexAt() case final rune?) return _plain(rune);
    if (!_isNext(r'\')) return _plain(_rune());
    final (marked, letter) = _marked();
    return switch (letter) {
      _ when !marked => _plain(letter),
      _ when 'dDsSwW'.contains(letter) => (text: '\\$letter', code: null),
      _ => _plain(
        String.fromCharCode(
          const {
                'a': 7,
                'b': 8,
                't': 9,
                'n': 10,
                'v': 11,
                'f': 12,
                'r': 13,
              }[letter] ??
              _fail('\\$letter means nothing to the Core'),
        ),
      ),
    };
  }

  ({String text, int? code}) _plain(String rune) =>
      (text: _literal(rune, marked: r'\^[]-&~'), code: rune.runes.single);

  String _literal(String rune, {String marked = r'\.+*?|[]{}^$'}) {
    if (_unwritable.hasMatch(rune)) {
      final code = rune.runes.single.toRadixString(16).padLeft(2, '0');
      return '\\x$code';
    }
    return marked.contains(rune) ? '\\$rune' : rune;
  }

  String _rune() {
    final rune = String.fromCharCode(_text.substring(_at).runes.first);
    _at += rune.length;
    return rune;
  }

  bool _isNext(String text) => _text.startsWith(text, _at);

  bool _take(String text) {
    final isNext = _isNext(text);
    if (isNext) _at += text.length;
    return isNext;
  }

  Never _fail(String reason) => throw FormatException(reason, _text, _at);
}
