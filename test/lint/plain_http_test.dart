import 'dart:io';

import 'package:test/test.dart';

import 'sources.dart';

final _plainHttp = RegExp(
  r'http://(?!127\\?\.0\\?\.0\\?\.1|localhost|\[::1\])\S*',
);

/// What goes over a pipe or through SSH, and an address the user typed.
const _allowed = {
  'lib/common/mintyx_deploy.dart': r'http://${panelAddress.hostHeader}',
  'lib/common/panel_client.dart': r'http://${address.hostHeader}',
  'lib/core/desktop/helper_client.dart': r'http://$_serviceName',
};

void main() {
  test('nothing built in asks for an address without encryption', () {
    final found = [
      for (final entity in sourceEntities())
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            !entity.path.startsWith('lib/l10n/'))
          for (final match in _plainHttp.allMatches(entity.readAsStringSync()))
            if (!match[0]!.startsWith(
              _allowed[entity.path.replaceAll(r'\', '/')] ?? '\n',
            ))
              '${entity.path}: ${match[0]}',
    ];
    expect(found, isEmpty);
  });
}
