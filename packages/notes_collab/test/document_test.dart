import 'dart:convert';
import 'dart:io';

import 'package:notes_collab/notes_collab.dart';
import 'package:test/test.dart';

void main() {
  test(
    'native runtime reads the web snapshot and a peer receives its edit',
    () async {
      final cases = jsonDecode(
        File('test/fixtures/text8_seeds.json').readAsStringSync(),
      ) as List<Object?>;
      final seed = cases.cast<Map<String, Object?>>().firstWhere(
        (row) => row['input'] == '# Přehled',
      );
      final peer = await CollabDocument.open(markdown: '# Přehled');
      addTearDown(peer.dispose);
      expect(base64Encode(await peer.state), seed['state']);
      final local = await CollabDocument.open(
        markdown: 'stale disk copy',
        state: base64Decode(seed['state'] as String),
      );
      addTearDown(local.dispose);
      expect(local.markdown, '# Přehled');
      final fromNative = await local.edit('# Nový přehled');
      await peer.apply(fromNative);
      expect(peer.markdown, '# Nový přehled');
      expect(await local.edit('# Nový přehled'), isEmpty);
    },
  );

  test(
    'native runtime can edit around links, math and a details block',
    () async {
      final cases = jsonDecode(
        File('test/fixtures/text8_seeds.json').readAsStringSync(),
      ) as List<Object?>;
      final seed = cases.cast<Map<String, Object?>>().firstWhere(
        (row) => (row['input'] as String).startsWith('First *text* and [['),
      );
      final source = seed['input'] as String;
      final doc = await CollabDocument.open(markdown: source);
      addTearDown(doc.dispose);
      expect(base64Encode(await doc.state), seed['state']);
      final peer = await CollabDocument.open(
        markdown: source,
        state: base64Decode(seed['state'] as String),
      );
      addTearDown(peer.dispose);
      final edited = source.replaceFirst('First', 'New');
      await peer.apply(await doc.edit(edited));
      expect(peer.markdown, edited);
      final previous = await peer.state;
      await expectLater(
        peer.edit('[term][id]\n\n[id]: https://example.org'),
        throwsA(isA<UnsupportedCollabMarkdown>()),
      );
      expect(await peer.state, previous);
    },
  );
}
