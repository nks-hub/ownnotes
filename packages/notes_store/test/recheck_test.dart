import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

void main() {
  late NotesDatabase db;
  late SyncCoordinator sync;
  late Map<String, Object?> server;
  late List<String> methods;
  Future<void> Function()? onRead;
  void Function(http.Request)? onWrite;
  late int reads;

  const intent = {
    'remoteId': 17,
    'etag': 'old',
    'title': 'Title',
    'content': 'sent',
    'category': 'Inbox',
    'favorite': false,
    'fields': {'content': 'sent'},
  };

  Future<void> operation({
    String reason = 'write_outcome_unknown',
    String kind = 'update',
    Map<String, Object?> payload = intent,
    String id = 'operation',
  }) => db
      .into(db.operations)
      .insert(
        OperationsCompanion.insert(
          id: id,
          accountId: 'account',
          noteId: 'note',
          revision: 2,
          kind: kind,
          payload: jsonEncode(payload),
          state: const Value('needsDecision'),
          errorCode: Value(reason),
        ),
      );

  Future<LocalNote> note() async => (await db.note('account', 'note'))!;
  Future<Operation> pending() => db.select(db.operations).getSingle();

  setUp(() async {
    db = NotesDatabase(NativeDatabase.memory());
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'account',
            server: 'https://cloud.test',
            loginName: 'user',
            credentialRef: 'reference',
          ),
        );
    await db
        .into(db.localNotes)
        .insert(
          LocalNotesCompanion.insert(
            id: 'note',
            accountId: 'account',
            remoteId: const Value(17),
            title: 'Title',
            content: 'sent',
            category: const Value('Inbox'),
            etag: const Value('old'),
            baseContent: const Value('before'),
            baseTitle: const Value('Title'),
            baseCategory: const Value('Inbox'),
            baseFavorite: const Value(false),
            syncState: const Value('needsDecision'),
            revision: const Value(2),
            updatedAt: 1,
          ),
        );
    server = {
      'id': 17,
      'etag': 'fresh',
      'content': 'sent',
      'title': 'Title',
      'category': 'Inbox',
      'favorite': false,
      'readonly': false,
      'modified': 20,
    };
    methods = [];
    reads = 0;
    onRead = null;
    onWrite = null;
    sync = SyncCoordinator(
      db,
      (_) async => NotesClient(
        base: ServerBase.parse('https://cloud.test'),
        loginName: 'user',
        appPassword: 'fake',
        transport: MockClient((r) async {
          methods.add(r.method);
          final detail = r.url.path.endsWith('/notes/17');
          if (r.method != 'GET') {
            expect(onWrite != null, isTrue);
            onWrite!(r);
          } else if (detail) {
            expect(r.headers.containsKey('if-none-match'), false);
            reads++;
            await onRead?.call();
          }
          return http.Response(
            jsonEncode(detail ? server : [server]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
  });
  tearDown(() => db.close());

  for (final reason in [
    'write_outcome_unknown',
    'interrupted_write',
    'receipt_differs_from_intent',
  ]) {
    test('manual refresh confirms the sent content for $reason', () async {
      await operation(reason: reason);
      await sync.sync('account');
      expect(reads, 0);
      expect((await pending()).state, 'needsDecision');
      server['favorite'] = true;
      await sync.sync('account', relist: true);
      expect(reads, 1);
      expect((await pending()).state, 'done');
      final current = await note();
      expect(current.syncState, 'clean');
      expect(current.etag, 'fresh');
      expect(current.content, 'sent');
      expect(current.favorite, true);
      expect(methods.toSet(), {'GET'});
    });
  }

  test('typing during the GET keeps the latest local draft', () async {
    await operation();
    onRead = () async {
      await db.saveDraft(
        accountId: 'account',
        id: 'note',
        revision: 2,
        title: 'Title',
        content: 'new local edit',
        category: 'Inbox',
        favorite: false,
      );
    };
    await sync.sync('account', relist: true);
    final current = await note();
    expect((await pending()).state, 'done');
    expect(current.content, 'new local edit');
    expect(current.baseContent, 'sent');
    expect(current.syncState, 'draft');
    expect(methods.toSet(), {'GET'});
  });

  test('different text with a newer ETag remains a decision', () async {
    await operation();
    server['content'] = 'other text';
    await sync.sync('account', relist: true);
    expect(reads, 1);
    expect((await pending()).state, 'needsDecision');
    final current = await note();
    expect(current.content, 'sent');
    expect(current.baseContent, 'before');
    expect(current.etag, 'old');
  });

  test(
    'a verified untouched base queues the latest local text for a later conditional PUT',
    () async {
      await operation();
      server.addAll({'etag': 'old', 'content': 'before'});
      await db.keepCopy(await note(), 'device', reason: 'compared');
      onRead = () async {
        await db.saveDraft(
          accountId: 'account',
          id: 'note',
          revision: 2,
          title: 'Title',
          content: 'newer text on the phone',
          category: 'Inbox',
          favorite: false,
        );
      };
      await sync.sync('account', relist: true);
      expect(reads, 1);
      expect(methods.toSet(), {'GET'});
      expect((await pending()).state, 'dismissed');
      final draft = await note();
      expect(draft.syncState, 'draft');
      expect(draft.content, 'newer text on the phone');
      expect(draft.baseContent, 'before');
      expect(draft.etag, 'old');
      expect((await db.select(db.recoveryCopies).getSingle()).content, 'sent');

      onRead = null;
      onWrite = (request) {
        expect(request.method, 'PUT');
        expect(request.headers['if-match'], '"old"');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['content'], 'newer text on the phone');
        server.addAll({'etag': 'applied', 'content': body['content']});
      };
      await sync.sync('account');
      expect(methods.where((m) => m == 'PUT'), hasLength(1));
      expect((await note()).syncState, 'clean');
    },
  );

  for (final (reason, etag, category) in [
    ('write_outcome_unknown', 'different', 'Inbox'),
    ('interrupted_write', 'old', 'another category'),
    ('receipt_differs_from_intent', 'old', 'Inbox'),
  ]) {
    test(
      'rejects insufficient proof of an untouched base: $reason, $etag, $category',
      () async {
        await operation(reason: reason);
        server.addAll({
          'etag': etag,
          'content': 'before',
          'category': category,
        });
        await sync.sync('account', relist: true);
        expect((await pending()).state, 'needsDecision');
        expect((await note()).content, 'sent');
        expect(methods.toSet(), {'GET'});
      },
    );
  }

  for (final stored in ['"old"', 'W/"old"']) {
    test(
      'does not turn a header-shaped stored tag into proof: $stored',
      () async {
        await operation(payload: {...intent, 'etag': stored});
        await db
            .update(db.localNotes)
            .write(LocalNotesCompanion(etag: Value(stored)));
        server.addAll({'etag': 'old', 'content': 'before'});
        await sync.sync('account', relist: true);
        expect((await pending()).state, 'needsDecision');
        expect(methods.toSet(), {'GET'});
      },
    );
  }

  test(
    'an incomplete original base cannot prove an unapplied update',
    () async {
      await operation();
      await db
          .update(db.localNotes)
          .write(const LocalNotesCompanion(baseCategory: Value(null)));
      server.addAll({'etag': 'old', 'content': 'before'});
      await sync.sync('account', relist: true);
      expect((await pending()).state, 'needsDecision');
    },
  );

  test(
    'keeps a saved result even when the original base is unchanged',
    () async {
      await operation();
      server.addAll({'etag': 'old', 'content': 'before'});
      await db.keepCopy(
        await note(),
        'result',
        content: 'edited recovery text',
      );
      await sync.sync('account', relist: true);
      expect(reads, 0);
      expect((await pending()).state, 'needsDecision');
      expect(
        (await db.select(db.recoveryCopies).getSingle()).content,
        'edited recovery text',
      );
    },
  );

  test('a server rename cannot confirm a different submitted title', () async {
    await operation(
      payload: {
        ...intent,
        'fields': {'title': 'Title', 'content': 'sent'},
      },
    );
    server['title'] = 'Title (2)';
    await sync.sync('account', relist: true);
    expect((await pending()).state, 'needsDecision');
    expect((await note()).title, 'Title');
    expect((await note()).etag, 'old');
  });

  test('keeps a conflicting newer local category for the user', () async {
    await operation();
    await db.saveDraft(
      accountId: 'account',
      id: 'note',
      revision: 2,
      title: 'Title',
      content: 'sent',
      category: 'Personal',
      favorite: false,
    );
    server['category'] = 'Work';
    await sync.sync('account', relist: true);
    expect((await pending()).state, 'needsDecision');
    expect((await note()).category, 'Personal');
    expect((await note()).etag, 'old');
  });

  test('an account generation change invalidates an in-flight read', () async {
    await operation();
    onRead = () async {
      await db
          .update(db.accounts)
          .write(const AccountsCompanion(generation: Value(2)));
    };
    await sync.sync('account', relist: true);
    expect((await pending()).state, 'needsDecision');
    expect((await note()).etag, 'old');
  });

  test('never routes a shared note through a Notes update check', () async {
    await operation();
    await db
        .update(db.localNotes)
        .write(
          const LocalNotesCompanion(
            kind: Value('shared'),
            davPath: Value('Shared/file.md'),
          ),
        );
    await sync.sync('account', relist: true);
    expect(reads, 0);
    expect((await pending()).state, 'needsDecision');
  });

  test('keeps an incoming share that is also in the Notes folder', () async {
    await operation();
    await db
        .update(db.localNotes)
        .write(const LocalNotesCompanion(sharedWithMe: Value(true)));
    await sync.sync('account', relist: true);
    expect(reads, 0);
    expect((await pending()).state, 'needsDecision');
  });

  for (final kind in ['result', 'device']) {
    test(
      'keeps a saved $kind from a comparison opened during the GET',
      () async {
        await operation();
        onRead = () async {
          await db.keepCopy(
            await note(),
            kind,
            reason: kind == 'device' ? 'compared' : null,
            content: 'work in progress',
          );
        };
        await sync.sync('account', relist: true);
        expect(reads, 1);
        expect((await pending()).state, 'needsDecision');
        expect((await note()).syncState, 'needsDecision');
        expect(
          (await db.select(db.recoveryCopies).getSingle()).content,
          'work in progress',
        );
        onRead = null;
        await sync.sync('account', relist: true);
        expect(reads, kind == 'result' ? 1 : 2);
        expect(
          (await pending()).state,
          kind == 'result' ? 'needsDecision' : 'done',
        );
      },
    );
  }

  test('honors a user decision made during the GET', () async {
    await operation();
    onRead = () async {
      await NoteRecovery(db).useRemote(
        expected: await note(),
        remote: parseNote(server) as RemoteNote,
        keepLocal: true,
        content: 'chosen locally',
      );
    };
    await sync.sync('account', relist: true);
    expect((await pending()).state, 'dismissed');
    expect((await note()).content, 'chosen locally');
    expect((await note()).syncState, 'draft');
  });

  for (final (kind, reason) in [
    ('create', 'interrupted_write'),
    ('delete', 'write_outcome_unknown'),
    ('update', 'remote_conflict'),
  ]) {
    test('does not reinterpret $kind with $reason', () async {
      await operation(kind: kind, reason: reason);
      await sync.sync('account', relist: true);
      expect(reads, 0);
      expect((await pending()).state, 'needsDecision');
    });
  }

  test(
    'does not apply an ambiguous second operation for the same note',
    () async {
      await operation();
      await operation(id: 'another', reason: 'remote_conflict');
      await sync.sync('account', relist: true);
      expect(reads, 0);
      expect((await note()).syncState, 'needsDecision');
    },
  );
}
