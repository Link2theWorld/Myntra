import 'dart:math';

/// What the groups made here begin with, which no profile can guess. Read it on
/// the main isolate only, since any other draws its own.
final concordInnerName = 'Myntra ${_randomHex()}';

final concordServersGroup = '$concordInnerName servers';

final concordDownloadGroup = '$concordInnerName downloads';

final concordFirstListGroup = '$concordInnerName lists';

String _randomHex() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

bool isConcordInnerGroup(Object? name) => '$name'.startsWith(concordInnerName);

final _inner =
    '$concordInnerName'
    r'(?: (?:[\da-f]{12}|servers|downloads|lists)\b)?';
final _leavingInner = RegExp('$_inner\\[(.+)\\]');
final _innerAlone = RegExp('$_inner ?');

/// What the Core says, without the names it alone was given.
String withoutConcordInnerGroups(String text) => text
    .replaceAllMapped(_leavingInner, (match) => match[1]!)
    .replaceAll(_innerAlone, '');

Map<String, dynamic> concordInnerGroup(String name, Iterable<String> members) =>
    {
      'name': name,
      'type': 'select',
      'hidden': true,
      'proxies': [...members],
    };
