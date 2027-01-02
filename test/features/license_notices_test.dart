import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/features/licenses/license_notices.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<String> _read(String text) => [
  for (final block in LicenseNotice(name: '', texts: [text]).readBlocks())
    block.text,
];

String _joined(String text) => text.replaceAll(RegExp(r'\s'), '').toLowerCase();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bundled font licenses', () {
    test('ship in the app as they are in the repository', () async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      expect(manifest.listAssets(), contains(fontLicensesAsset));
      expect(
        await rootBundle.loadString(fontLicensesAsset, cache: false),
        File(fontLicensesAsset).readAsStringSync(),
      );
    });

    test('name every bundled font', () async {
      final names = [
        for (final notice in await loadFontNotices()) _joined(notice.name),
      ];
      final families =
          jsonDecode(
                await rootBundle.loadString('FontManifest.json', cache: false),
              )
              as List;
      final files = [
        for (final family in families.cast<Map<String, dynamic>>())
          for (final font in (family['fonts'] as List).cast<Map>())
            if ((font['asset'] as String).startsWith('assets/fonts/'))
              font['asset'] as String,
      ];

      expect(files, hasLength(names.length));
      for (final file in files) {
        final font = p.basenameWithoutExtension(file).split('-').first;
        expect(names, contains(startsWith(_joined(font))), reason: file);
      }
    });

    test('carry the whole OFL and the credit CC BY asks for', () async {
      final [jetBrainsMono, twemoji] = await loadFontNotices();

      expect(jetBrainsMono.name, 'JetBrains Mono 2.304');
      expect(
        jetBrainsMono.fullText,
        allOf(
          contains(
            'Copyright 2020 The JetBrains Mono Project Authors '
            '(https://github.com/JetBrains/JetBrainsMono)',
          ),
          contains('SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007'),
          endsWith('OTHER DEALINGS IN THE FONT SOFTWARE.'),
          isNot(contains('```')),
        ),
      );
      expect(twemoji.name, 'Twemoji COLRv0 (vNov22)');
      expect(
        twemoji.fullText,
        allOf(
          contains('Copyright 2019 Twitter, Inc and other contributors'),
          contains('https://creativecommons.org/licenses/by/4.0/'),
          contains('https://github.com/Emoji-COLRv0/Emoji-COLRv0'),
        ),
      );
    });
  });

  test('reads sections from a file with Windows line endings', () {
    final notices = parseLicenseSections(
      '# Fonts\r\n\r\n## One 1.0\r\n\r\nFirst.\r\n\r\n```text\r\nTerms.\r\n```\r\n'
      '\r\n## Two\r\n\r\nSecond.\r\n',
    );

    expect([for (final notice in notices) notice.name], ['One 1.0', 'Two']);
    expect(notices.first.texts, ['First.\n\nTerms.']);
    expect(notices.last.texts, ['Second.']);
  });

  group('component licenses', () {
    tearDown(LicenseRegistry.reset);

    test('gather by component without the app itself', () async {
      LicenseRegistry.addLicense(
        () => Stream.fromIterable(const [
          LicenseEntryWithLineBreaks(['zlib', 'fl_clash'], 'Zlib terms.'),
          LicenseEntryWithLineBreaks(['Angle', 'zlib'], 'BSD terms.'),
          LicenseEntryWithLineBreaks(['rust_api'], 'TODO'),
          LicenseEntryWithLineBreaks(['myntra_native'], 'MINTNC terms.'),
        ]),
      );

      final notices = await loadComponentNotices();

      expect([for (final notice in notices) notice.name], ['Angle', 'zlib']);
      expect(notices.last.texts, ['Zlib terms.', 'BSD terms.']);
      expect(
        [for (final block in notices.last.readBlocks()) block.isOpening],
        [true, true],
      );
    });
  });

  group('a license reads', () {
    test('joined where it was wrapped and broken where it was not', () {
      expect(
        _read('''
MIT License

Copyright (c) 2024 The First Author
Copyright (c) 2025 The Second Author

Permission is granted to anyone who gets a copy
of this software.
PREAMBLE
This license lets people share what they make
with few conditions.
'''),
        [
          'MIT License',
          'Copyright (c) 2024 The First Author',
          'Copyright (c) 2025 The Second Author',
          'Permission is granted to anyone who gets a copy of this software.',
          'PREAMBLE',
          'This license lets people share what they make with few conditions.',
        ],
      );
    });

    test('with lists set in and titles centered', () {
      final blocks = const LicenseNotice(
        name: '',
        texts: [
          '''
                          Some License
                          Version 2.0

   Redistribution is permitted provided that the following conditions are
   met:

       1. Redistributions of source code must retain the above copyright
          notice.
       2. Redistributions in binary form must reproduce it.
''',
        ],
      ).readBlocks();

      expect(
        [
          for (final block in blocks)
            (block.text, block.level, block.isCentered),
        ],
        [
          ('Some License', 0, true),
          ('Version 2.0', 0, true),
          (
            'Redistribution is permitted provided that the following '
                'conditions are met:',
            0,
            false,
          ),
          (
            '1. Redistributions of source code must retain the above '
                'copyright notice.',
            1,
            false,
          ),
          ('2. Redistributions in binary form must reproduce it.', 1, false),
        ],
      );
    });

    test('without comment marks, boxes and rulers', () {
      expect(
        _read('''
// All rights reserved by the people who wrote it,
// and by nobody else.
//
// -----------------------

****************************
*                          *
*  6. Disclaimer           *
*  -------------           *
*                          *
****************************

----------------------------
SOME LICENSE Version 1.1
----------------------------
'''),
        [
          'All rights reserved by the people who wrote it, and by nobody else.',
          '6. Disclaimer',
          'SOME LICENSE Version 1.1',
        ],
      );
    });
  });
}
