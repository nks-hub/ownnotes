import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:notes_protocol/notes_protocol.dart';
import 'package:test/test.dart';

void main() {
  final env = Platform.environment;
  final url = env['OWNNOTES_LIVE_URL'];
  final user = env['OWNNOTES_LIVE_USER'];
  final password = env['OWNNOTES_LIVE_PASSWORD'];
  test(
    'lock and unlock one newly created note without changing its contents',
    () async {
      final transport = http.Client();
      addTearDown(transport.close);
      final base = ServerBase.parse(url!);
      final notes = NotesClient(
        base: base,
        transport: transport,
        loginName: user!,
        appPassword: password!,
      );
      final dav = SharingClient(
        base: base,
        transport: transport,
        loginName: user,
        appPassword: password,
      );
      final title =
          'ownnotes-file-lock-${DateTime.now().microsecondsSinceEpoch}';
      const body = 'Synthetic file lock test.';
      final note =
          await notes.create(content: body, title: title) as RemoteNote;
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
      final path = (await notes.get(note.id) as RemoteNote).internalPath!;
      addTearDown(() async {
        final state = await dav.fileLock(path, note.id);
        if (state.canUnlock) await dav.changeFileLock(state, lock: false);
      });
      final free = await dav.fileLock(path, note.id);
      expect(free.canLock, isTrue);
      final mine = await dav.changeFileLock(free, lock: true);
      expect(mine.kind, NoteLockKind.ownUser);
      expect(mine.holder, isNotEmpty);
      expect(mine.canUnlock, isTrue);
      await expectLater(
        dav.changeFileLock(free, lock: true),
        throwsA(isA<FileLockChanged>()),
      );
      expect(
        (await dav.changeFileLock(mine, lock: false)).kind,
        NoteLockKind.unlocked,
      );
      expect((await notes.get(note.id) as RemoteNote).content, body);
    },
    skip: url == null || user == null || password == null
        ? 'Dedicated live account required'
        : null,
  );
}
