import 'dart:async';

import 'package:fl_clash/desktop/launch/link_reader.dart';
import 'package:fl_clash/desktop/launch/link_request.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';

LinkRequest? _read(String link, {bool hasPanel = false}) =>
    readLinkRequest(Uri.parse(link), hasPanel: hasPanel);

Matcher _adds(String address) => isA<AddSubscription>().having(
  (request) => request.address.toString(),
  'address',
  address,
);

void main() {
  group('a link', () {
    test('adds a subscription from a page', () {
      const inner = 'https%3A%2F%2Fa.example%2Fs%3Ftoken%3D1%26flag%3D2';
      for (final link in [
        'myntra-concord://install-config?url=$inner',
        'myntra-concord://install-config/?name=x&url=$inner',
        'MYNTRA-CONCORD://Install-Config?url=$inner',
      ]) {
        expect(
          _read(link),
          _adds('https://a.example/s?token=1&flag=2'),
          reason: link,
        );
      }
    });

    test('adds nothing that is no page', () {
      for (final inner in [
        '',
        '?url=',
        '?url=file%3A%2F%2F%2Fetc%2Fpasswd',
        '?url=javascript%3Aalert(1)',
        '?url=a.example',
        '?url=https%3A%2F%2F',
        '?url=https%3A%2F%2F%5B',
        '?url=%zz',
        '?url=%',
        '?url=%E6%88',
      ]) {
        final link = 'myntra-concord://install-config$inner';
        expect(_read(link), isNull, reason: link);
      }
    });

    test('to pair says nothing but that', () {
      for (final rest in ['', '?code=1', '/%zz', '?%zz', '#x']) {
        expect(_read('myntra-concord://pair$rest'), isA<LookForPairing>());
      }
    });

    test('opens a panel in the standard edition only', () {
      const link = 'myntra://panel?id=1';
      expect(_read(link), isNull);
      expect(
        _read(link, hasPanel: true),
        isA<OpenPanel>().having((it) => '${it.link}', 'link', link),
      );
      expect(_read('clash://panel?id=1', hasPanel: true), isNull);
    });

    test('that asks for something else asks for nothing', () {
      for (final link in ['myntra-concord://', 'myntra-concord://quit']) {
        expect(_read(link), isNull, reason: link);
      }
    });
  });

  group('the reader', () {
    late FakeLaunch launch;
    late List<LinkRequest> asked;
    late List<Object> errors;

    setUp(() {
      launch = FakeLaunch();
      asked = [];
      errors = [];
    });

    LinkReader reader([Future<void> Function(LinkRequest request)? answer]) =>
        LinkReader(
          launch: launch,
          hasPanel: false,
          onRequest: (request) async {
            asked.add(request);
            await answer?.call(request);
          },
          onError: (error, _) => errors.add(error),
        );

    Uri add(String name) => Uri.parse(
      'myntra-concord://install-config?url=https%3A%2F%2F$name.example',
    );

    test('takes what came before it, in order and once', () async {
      launch
        ..openLink(add('a'))
        ..openLink(Uri.parse('myntra-concord://unknown'))
        ..openLink(Uri.parse('myntra-concord://install-config?url=%zz'))
        ..openLink(add('b'));
      final first = reader();
      await pumpEventQueue();
      expect(asked, [_adds('https://a.example'), _adds('https://b.example')]);
      await first.close();
      reader();
      await pumpEventQueue();
      expect(asked, hasLength(2));
      expect(errors, isEmpty);
    });

    test('asks one question at a time', () async {
      final answer = Completer<void>();
      reader((_) => answer.future);
      launch
        ..openLink(add('a'))
        ..openLink(add('b'));
      await pumpEventQueue();
      expect(asked, hasLength(1));
      // While the question is open, the same link is the same question.
      launch.openLink(add('a'));
      await pumpEventQueue();
      answer.complete();
      await pumpEventQueue();
      expect(asked, hasLength(2));
    });

    test('goes on after one that failed, and leaves it', () async {
      var fails = true;
      final first = reader((_) async {
        if (fails) {
          fails = false;
          throw StateError('no place for it');
        }
      });
      launch
        ..openLink(add('a'))
        ..openLink(add('b'));
      await pumpEventQueue();
      expect(asked, hasLength(2));
      expect(errors, hasLength(1));
      // Opened once more, it gets another try.
      launch.openLink(add('a'));
      await pumpEventQueue();
      expect(asked, hasLength(3));
      await first.close();
      reader();
      await pumpEventQueue();
      expect(asked, hasLength(3));
    });

    test('leaves the rest to whoever comes after it', () async {
      final answer = Completer<void>();
      final first = reader((_) => answer.future);
      launch
        ..openLink(add('a'))
        ..openLink(add('b'));
      await pumpEventQueue();
      await first.close();
      expect(launch.isLeaving, isTrue);
      answer.complete();
      await pumpEventQueue();
      expect(asked, hasLength(1));
      reader();
      await pumpEventQueue();
      expect(launch.isLeaving, isFalse);
      expect(asked.last, _adds('https://b.example'));
      expect(asked, hasLength(2));
    });
  });
}
