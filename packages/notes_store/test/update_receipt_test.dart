import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

const original = <String, Object>{
  'id': 42,
  'etag': 'v1',
  'title': 'Original',
  'content': 'Initial text',
  'category': 'Inbox',
  'favorite': false,
  'readonly': false,
  'modified': 1,
};

http.Response jsonResponse(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  late NotesDatabase db;
  late LocalNote originalNote;
  late List<Map<String, Object?>> patches;

  setUp(() async {
    db = NotesDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'account',
            server: 'https://cloud.test/',
            loginName: 'user',
            credentialRef: 'test',
          ),
        );
    await db.applyPull('account', 0, [parseNote(original)]);
    originalNote = await db.select(db.localNotes).getSingle();
    patches = [];
  });

  Future<LocalNote> note() async =>
      (await db.note('account', originalNote.id))!;

  Future<void> edit({
    String? title,
    String? content,
    String? category,
    bool? favorite,
  }) async {
    final current = await note();
    await db.saveDraft(
      accountId: current.accountId,
      id: current.id,
      revision: current.revision,
      title: title ?? current.title,
      content: content ?? current.content,
      category: category ?? current.category,
      favorite: favorite ?? current.favorite,
    );
  }

  Future<void> sync(
    Map<String, Object> returned, {
    required bool lostResponse,
    Future<void> Function()? duringPut,
    Future<void> Function()? duringReadback,
  }) async {
    final remote = {...original, ...returned, 'etag': 'v2'};
    final coordinator = SyncCoordinator(
      db,
      (_) async => NotesClient(
        base: ServerBase.parse('https://cloud.test/'),
        loginName: 'user',
        appPassword: 'secret',
        transport: MockClient((request) async {
          if (request.method == 'PUT') {
            patches.add(jsonDecode(request.body) as Map<String, Object?>);
            await duringPut?.call();
            if (lostResponse) return http.Response('', 500);
            return jsonResponse(remote);
          }
          if (request.url.pathSegments.last == '42') {
            await duringReadback?.call();
            return jsonResponse(remote);
          }
          // An id-only pull cannot repair an incorrect receipt.
          return jsonResponse([
            {'id': 42},
          ]);
        }),
      ),
    );
    await coordinator.sync('account');
  }

  test(
    'a local edit during a later GET survives the verified rename',
    () async {
      await edit(title: 'Renamed');
      await sync(
        {'title': 'Renamed', 'content': 'Server edit'},
        lostResponse: true,
        duringReadback: () => edit(favorite: true),
      );
      final row = await note();
      expect(patches.single, {'title': 'Renamed'});
      expect(row.syncState, 'draft');
      expect((row.favorite, row.baseFavorite), (true, false));
      expect((row.content, row.baseContent), ('Server edit', 'Server edit'));
      expect((row.title, row.baseTitle), ('Renamed', 'Renamed'));
    },
  );

  for (final lostResponse in [false, true]) {
    final source = lostResponse ? 'later GET' : 'PUT response';
    test('$source offers a copy for edits blocked by lost access', () async {
      await edit(content: 'First');
      await sync(
        {'content': 'First', 'readonly': true},
        lostResponse: lostResponse,
        duringPut: () => edit(content: 'Second', category: 'Moved'),
      );
      final blocked = await note();
      final recovery = NoteRecovery(db);
      expect((blocked.content, blocked.baseContent), ('Second', 'First'));
      expect((blocked.category, blocked.baseCategory), ('Moved', 'Inbox'));
      expect((blocked.readonly, blocked.syncState), (true, 'needsDecision'));
      expect(await recovery.reason(blocked), 'remote_readonly');
      await sync({'content': 'First', 'readonly': true}, lostResponse: false);
      expect(patches, [
        {'content': 'First'},
      ]);
      final operations = await db.select(db.operations).get();
      expect(
        operations.map((op) => op.state),
        unorderedEquals(['done', 'needsDecision']),
      );
      final id = await recovery.copyAsNew(blocked);
      final copy = (await db.note('account', id))!;
      expect(
        (copy.content, copy.category, copy.readonly),
        ('Second', 'Moved', false),
      );
    });

    test('$source adopts a change to an unsent field', () async {
      await edit(content: 'Edited');
      await sync({
        'content': 'Edited',
        'favorite': true,
      }, lostResponse: lostResponse);
      final row = await note();
      expect(patches.single, {'content': 'Edited'});
      expect(row.syncState, 'clean');
      expect(row.favorite, isTrue);
      expect(row.baseFavorite, isTrue);
      expect(row.etag, 'v2');
    });

    test('$source preserves edits made while the PUT is in flight', () async {
      await edit(content: 'First', title: 'New title');
      await sync(
        {'content': 'First', 'title': 'New title', 'favorite': true},
        lostResponse: lostResponse,
        duringPut: () =>
            edit(content: 'Next', title: 'Next title', category: 'Moved'),
      );
      final row = await note();
      expect(row.syncState, 'draft');
      expect(
        (row.title, row.content, row.category, row.favorite),
        ('Next title', 'Next', 'Moved', true),
      );
      expect(
        (row.baseTitle, row.baseContent, row.baseCategory, row.baseFavorite),
        ('New title', 'First', 'Inbox', true),
      );
    });
  }

  test('a favorite changed during a permission loss still uploads', () async {
    await edit(content: 'First');
    await sync(
      {'content': 'First', 'readonly': true},
      lostResponse: true,
      duringPut: () => edit(favorite: true),
    );
    expect((await note()).syncState, 'draft');
    await sync({
      'content': 'First',
      'readonly': true,
      'favorite': true,
    }, lostResponse: false);
    expect(patches, [
      {'content': 'First'},
      {'favorite': true},
    ]);
    expect((await note()).syncState, 'clean');
  });

  test(
    'a read-only draft left by an older client enters recovery once',
    () async {
      await edit(title: 'My title');
      await db
          .update(db.localNotes)
          .write(const LocalNotesCompanion(readonly: Value(true)));
      for (var i = 0; i < 2; i++) {
        await sync({'readonly': true}, lostResponse: false);
      }
      final row = await note();
      final status = await db.syncStatus('account');
      expect((row.title, row.baseTitle), ('My title', 'Original'));
      expect((status.pendingUploads, status.decisions), (0, 1));
      expect(await NoteRecovery(db).reason(row), 'remote_readonly');
      expect((await db.select(db.operations).get()).length, 1);
      expect(patches, isEmpty);
    },
  );

  for (final field in ['title', 'category']) {
    test(
      'GET cannot confirm a different $field after the PUT failed',
      () async {
        await edit(title: 'Local name', category: 'Local folder');
        await sync({
          'title': 'Local name',
          'category': 'Local folder',
          field: 'Unrelated change',
        }, lostResponse: true);
        final row = await note();
        expect(row.syncState, 'needsDecision');
        expect((row.title, row.category), ('Local name', 'Local folder'));
        expect(
          (await db.select(db.operations).getSingle()).state,
          'needsDecision',
        );
      },
    );
  }

  test(
    'an unsent field edited differently on each side requires a decision',
    () async {
      await edit(content: 'Sent');
      await sync(
        {'content': 'Sent', 'category': 'Server folder'},
        lostResponse: true,
        duringPut: () => edit(category: 'Local folder'),
      );
      final row = await note();
      expect(row.syncState, 'needsDecision');
      expect((row.content, row.category), ('Sent', 'Local folder'));
    },
  );
}
