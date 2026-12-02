import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:notes_protocol/notes_protocol.dart';
import 'package:test/test.dart';

void main() {
  final env = Platform.environment;
  final url = env['OWNNOTES_LIVE_URL'];
  final user = env['OWNNOTES_LIVE_USER'];
  final password = env['OWNNOTES_LIVE_PASSWORD'];
  test(
    'two Text sessions exchange Yjs updates and reopen saved Markdown',
    () async {
      final transport = http.Client();
      addTearDown(transport.close);
      final notes = NotesClient(
        base: ServerBase.parse(url!),
        transport: transport,
        loginName: user!,
        appPassword: password!,
      );
      final title =
          'ownnotes-text-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}';
      final note = await notes.create(content: 'fixture', title: title);
      addTearDown(() async {
        await notes.delete(note.id);
        await expectLater(
          notes.get(note.id),
          throwsA(
            isA<NotesHttpException>().having(
              (e) => e.statusCode,
              'status',
              404,
            ),
          ),
        );
      });
      final a = await notes.openTextSession(note.id);
      addTearDown(a.close);
      final b = await notes.openTextSession(note.id);
      addTearDown(b.close);
      expect(a.readOnly || b.readOnly, isFalse);
      expect(a.initialContent, 'fixture');
      expect(b.initialContent, 'fixture');
      // Yjs V1 differential updates and final full state of a 'default'
      // XmlFragment with a paragraph containing 'fixture edited twice'.
      final edit = base64Decode('AQE7AIQACAcgZWRpdGVkAA==');
      final append = base64Decode('AQE7B4Q7BgYgdHdpY2UA');
      final state = base64Decode(
        'AgE7AIQACA0gZWRpdGVkIHR3aWNlBQAABwEHZGVmYXVsdAMJcGFyYWdyYXBoBwAAAAYEAAABB2ZpeHR1cmUoAAAAA2RpcgF3A2x0cocAAAMJcGFyYWdyYXBoAA==',
      );
      final pushed = await a.push(a.initialVersion, [edit]);
      expect(pushed.updates, [edit]);
      final seen = await b.sync(b.initialVersion);
      expect(seen.updates, [edit]);
      expect(seen.version, pushed.version);
      final replied = await b.push(seen.version, [append]);
      expect((await a.sync(pushed.version)).updates, [append]);
      expect((await a.sync(a.initialVersion)).updates, [edit, append]);
      expect(
        await b.save(
          replied.version,
          markdown: 'fixture edited twice',
          documentState: state,
        ),
        isTrue,
      );
      expect(
        (await notes.get(note.id) as RemoteNote).content,
        'fixture edited twice',
      );
      final joined = await notes.openTextSession(note.id);
      addTearDown(joined.close);
      expect(joined.initialState, state);
      expect(joined.initialVersion, replied.version);
      expect((await joined.sync(joined.initialVersion)).updates, isEmpty);
    },
    skip: url == null || user == null || password == null
        ? 'Dedicated live account required'
        : null,
  );
}
