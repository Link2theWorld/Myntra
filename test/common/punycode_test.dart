import 'package:fl_clash/common/punycode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('punycode goes there and back', () {
    // The first three are samples of RFC 3492, section 7.1.
    const samples = {
      '他们为什么不说中文': 'ihqwcrb4cv8a8dqg056pqjye',
      'なぜみんな日本語を話してくれないのか': 'n8jok5ay5dzabd5bym9f0cm5685rrjetr6pdxa',
      '3年b組金八先生': '3b-ww4c5e180e575a65lsy2b',
      '博客': '9krq6q',
      'bücher': 'bcher-kva',
      'ü': 'tda',
    };
    for (final MapEntry(key: text, value: code) in samples.entries) {
      expect(punycodeEncode(text), code);
      expect(punycodeDecode(code), text);
    }
  });

  test('what is no punycode decodes to nothing', () {
    expect(punycodeDecode('9krq6'), isNull);
    expect(punycodeDecode('9k_q6q'), isNull);
    expect(punycodeDecode('99999999999999999999'), isNull);
  });

  test('a domain reads in the letters it was registered in', () {
    expect(domainText('xn--9krq6q.xn--fsqu00a.com'), '博客.例子.com');
    expect(domainText('xn--!.com'), 'xn--!.com');
  });
}
