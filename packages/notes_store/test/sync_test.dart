import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

Map<String, Object> remote(int id) => {
  'id': id,
  'etag': 'etag1',
  'title': 'Title',
  'content': 'local',
  'category': '',
  'favorite': false,
  'readonly': false,
  'modified': 10,
};
http.Response response(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
void main() {
  late NotesDatabase db;
  late String id;
  setUp(() async {
    db = NotesDatabase(NativeDatabase.memory());
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'a',
            server: 'https://cloud.test/',
            loginName: 'user',
            credentialRef: 'secret',
          ),
        );
    id = await db.createDraft('a');
    await db.saveDraft(
      accountId: 'a',
      id: id,
      revision: 1,
      title: 'Title',
      content: 'local',
      category: '',
      favorite: false,
    );
  });
  tearDown(() => db.close());
  SyncCoordinator coordinator(
    Future<http.Response> Function(http.Request) handle,
  ) => SyncCoordinator(
    db,
    (_) async => NotesClient(
      base: ServerBase.parse('https://cloud.test'),
      transport: MockClient(handle),
      loginName: 'user',
      appPassword: 'secret',
    ),
  );
  test('receipt preserves edits during request and fences old reads', () async {
    final sent = Completer<void>();
    final receipt = Completer<http.Response>();
    final sync = coordinator((r) async {
      if (r.method == 'POST') {
        sent.complete();
        return receipt.future;
      }
      return response([remote(17)]);
    });
    final work = sync.sync('a');
    await sent.future;
    await db.saveDraft(
      accountId: 'a',
      id: id,
      revision: 2,
      title: 'Title',
      content: 'newer',
      category: '',
      favorite: false,
    );
    receipt.complete(response(remote(17)));
    await work;
    final note = (await db.note('a', id))!;
    expect(note.remoteId, 17);
    expect(note.content, 'newer');
    expect(note.baseContent, 'local');
    expect(note.syncState, 'draft');
    expect(await db.applyPull('a', 0, [parseNote(remote(99))]), isFalse);
  });
  test('titleFromContent follows the server', () {
    expect(titleFromContent('\n\n# Shopping *list* #\nmilk'), 'Shopping list');
    expect(titleFromContent('- [ ] buy: milk/eggs?'), '[ ] buy milkeggs');
    expect(titleFromContent('..hidden\nx'), 'hidden');
    expect(titleFromContent('a\tb'), 'a b');
    expect(titleFromContent('č' * 120).runes.length, 100);
    expect(titleFromContent('  \n '), '');
  });
  test('CREATE accepts the file name the server chose', () async {
    // A title from the first line, "New note" for an empty text and a
    // "(2)" suffix for a taken name are all accepted.
    final untitled = await db.createDraft('a', content: 'text only');
    final blank = await db.createDraft('a');
    final stored = <Map<String, Object>>[];
    final titles = <Object?>[];
    final sync = coordinator((r) async {
      if (r.method != 'POST') return response(stored);
      final sent = jsonDecode(r.body) as Map<String, Object?>;
      titles.add(sent['title']);
      final note = {
        ...remote(
          sent['content'] == 'text only'
              ? 21
              : sent['content'] == ''
              ? 23
              : 22,
        ),
        'title': sent['title'] == ''
            ? 'New note'
            : sent['title'] == 'text only'
            ? 'text only'
            : 'Title (2)',
        'content': sent['content']! as String,
      };
      stored.add(note);
      return response(note);
    });
    await sync.sync('a');
    expect(titles, containsAll(['Title', 'text only', '']));
    final named = (await db.note('a', id))!;
    expect(named.syncState, 'clean');
    expect(named.title, 'Title (2)');
    final unnamed = (await db.note('a', untitled))!;
    expect(unnamed.syncState, 'clean');
    expect(unnamed.title, 'text only');
    expect(unnamed.baseTitle, 'text only');
    final empty = (await db.note('a', blank))!;
    expect(empty.syncState, 'clean');
    expect(empty.title, 'New note');

    // An editor opened before the receipt still saves an empty title.
    await db.saveDraft(
      accountId: 'a',
      id: untitled,
      revision: unnamed.revision,
      title: '',
      content: 'more text',
      category: '',
      favorite: false,
    );
    final puts = <Map<String, Object?>>[];
    final updated = {
      ...remote(21),
      'etag': 'etag2',
      'title': 'text only',
      'content': 'more text',
    };
    await coordinator((r) async {
      if (r.method != 'PUT') {
        return response([updated, stored.firstWhere((n) => n['id'] == 22)]);
      }
      puts.add(jsonDecode(r.body) as Map<String, Object?>);
      return response(updated);
    }).sync('a');
    expect(puts.single.containsKey('title'), isFalse);
    expect((await db.note('a', untitled))!.syncState, 'clean');
  });
  group('edited on two devices at once', () {
    Future<LocalNote> edited(String content) async {
      await db.markDeleted('a', id);
      await db.applyPull('a', 0, [
        parseNote({...remote(70), 'content': 'one\ntwo\nthree'}),
      ]);
      final note = await (db.select(
        db.localNotes,
      )..where((n) => n.remoteId.equals(70))).getSingle();
      await db.saveDraft(
        accountId: 'a',
        id: note.id,
        revision: note.revision,
        title: 'Title',
        content: content,
        category: '',
        favorite: false,
      );
      return note;
    }

    Future<List<String>> run(String server) async {
      var stored = {...remote(70), 'etag': 'etag2', 'content': server};
      final puts = <String>[];
      await coordinator((r) async {
        if (r.method == 'PUT') {
          puts.add(r.headers['If-Match']!);
          if (r.headers['If-Match'] != '"${stored['etag']}"') {
            return http.Response(
              jsonEncode(stored),
              412,
              headers: {'content-type': 'application/json'},
            );
          }
          final sent = jsonDecode(r.body) as Map<String, Object?>;
          stored = {...stored, 'etag': 'etag3', 'content': sent['content']!};
          return response(stored);
        }
        return response(r.url.pathSegments.last == 'notes' ? [stored] : stored);
      }).sync('a');
      return puts;
    }

    test('different lines are combined and sent again', () async {
      final note = await edited('ONE\ntwo\nthree');
      expect(await run('one\ntwo\nTHREE\nfour'), ['"etag1"', '"etag2"']);
      final stored = (await db.note('a', note.id))!;
      expect(stored.content, 'ONE\ntwo\nTHREE\nfour');
      expect(stored.syncState, 'clean');
    });

    test('the same line changed on both still asks', () async {
      final note = await edited('ONE\ntwo\nthree');
      expect(await run('One\ntwo\nthree'), ['"etag1"']);
      final stored = (await db.note('a', note.id))!;
      expect(stored.content, 'ONE\ntwo\nthree');
      expect(stored.syncState, 'needsDecision');
    });
  });
  group('rename', () {
    Future<LocalNote> edited(String content) async {
      await db.markDeleted('a', id);
      await db.applyPull('a', 0, [
        parseNote({...remote(50), 'content': content}),
      ]);
      final note = await (db.select(
        db.localNotes,
      )..where((n) => n.remoteId.equals(50))).getSingle();
      await db.saveDraft(
        accountId: 'a',
        id: note.id,
        revision: note.revision,
        title: 'Renamed',
        content: content,
        category: 'Work',
        favorite: false,
      );
      return note;
    }

    test('title and category changes are sent without attachments', () async {
      final note = await edited('plain text');
      final puts = <Map<String, Object?>>[];
      final renamed = {
        ...remote(50),
        'etag': 'etag2',
        'title': 'Renamed (2)',
        'category': 'Work',
        'content': 'plain text',
      };
      await coordinator((r) async {
        if (r.method == 'PUT') {
          puts.add(jsonDecode(r.body) as Map<String, Object?>);
          return response(renamed);
        }
        return response(puts.isEmpty ? [] : [renamed]);
      }).sync('a');
      expect(puts.single, {'title': 'Renamed', 'category': 'Work'});
      final stored = (await db.note('a', note.id))!;
      expect(stored.syncState, 'clean');
      expect(stored.title, 'Renamed (2)');
    });

    test('a note with attachments still asks before moving', () async {
      final note = await edited('![x](.attachments.50/x.png)');
      var puts = 0;
      await coordinator((r) async {
        if (r.method == 'PUT') puts++;
        return response([]);
      }).sync('a');
      expect(puts, 0);
      expect((await db.note('a', note.id))!.syncState, 'needsDecision');
    });

    test('a rename keeps attachments in the same folder', () async {
      final content = '![x](.attachments.50/x.png)';
      final note = await edited(content);
      await db.saveDraft(
        accountId: 'a',
        id: note.id,
        revision: note.revision + 1,
        title: 'Renamed',
        content: content,
        category: '',
        favorite: false,
      );
      final renamed = {
        ...remote(50),
        'etag': 'etag2',
        'title': 'Renamed',
        'content': content,
      };
      final puts = <Map<String, Object?>>[];
      await coordinator((r) async {
        if (r.method == 'PUT') {
          puts.add(jsonDecode(r.body) as Map<String, Object?>);
          return response(renamed);
        }
        return response([renamed]);
      }).sync('a');
      expect(puts.single, {'title': 'Renamed'});
      expect((await db.note('a', note.id))!.syncState, 'clean');
    });

    test('a category the server cleans is adopted', () async {
      final note = await edited('plain');
      final moved = {
        ...remote(50),
        'etag': 'etag2',
        'title': 'Renamed',
        'category': 'Work',
        'content': 'plain',
      };
      await db.saveDraft(
        accountId: 'a',
        id: note.id,
        revision: note.revision + 1,
        title: 'Renamed',
        content: 'plain',
        category: 'Work//',
        favorite: false,
      );
      await coordinator((r) async {
        if (r.method == 'PUT') return response(moved);
        return response([moved]);
      }).sync('a');
      final stored = (await db.note('a', note.id))!;
      expect(stored.syncState, 'clean');
      expect(stored.category, 'Work');
    });
  });

  test('later pulls send pruneBefore and keep id-only notes', () async {
    await db.markDeleted('a', id);
    final queries = <Map<String, String>>[];
    var serverIds = [70, 71];
    final sync = coordinator((r) async {
      queries.add(r.url.queryParameters);
      final pruned = r.url.queryParameters.containsKey('pruneBefore');
      return http.Response(
        jsonEncode([
          for (final id in serverIds) pruned ? {'id': id} : remote(id),
        ]),
        200,
        headers: {
          'content-type': 'application/json',
          'last-modified': 'Mon, 19 Oct 2026 10:00:00 GMT',
        },
      );
    });
    await sync.sync('a');
    expect(queries.single.containsKey('pruneBefore'), isFalse);
    await sync.sync('a');
    expect(queries.last['pruneBefore'], '1792404000');
    final notes = await db.select(db.localNotes).get();
    expect(notes.map((n) => n.remoteId), unorderedEquals([70, 71]));
    expect(notes.every((n) => n.content == 'local'), isTrue);

    // An id-only note that is not stored locally forces a full listing.
    serverIds = [70, 71, 72];
    queries.clear();
    await sync.sync('a');
    expect(queries.map((q) => q.containsKey('pruneBefore')), [true, false]);
    expect((await db.select(db.localNotes).get()).length, 3);
  });
  test('a read-only note can change only its favorite star', () async {
    await db.markDeleted('a', id);
    await db.applyPull('a', 0, [
      parseNote({...remote(80), 'readonly': true}),
    ]);
    final note = await (db.select(
      db.localNotes,
    )..where((n) => n.remoteId.equals(80))).getSingle();
    Future<int> save({String content = 'local', bool favorite = true}) =>
        db.saveDraft(
          accountId: 'a',
          id: note.id,
          revision: note.revision,
          title: 'Title',
          content: content,
          category: '',
          favorite: favorite,
        );
    await expectLater(save(content: 'edited'), throwsStateError);
    await save();
    final puts = <Object?>[];
    final starred = {...remote(80), 'readonly': true, 'favorite': true};
    await coordinator((r) async {
      if (r.method == 'PUT') {
        puts.add(jsonDecode(r.body));
        return response(starred);
      }
      return response([starred]);
    }).sync('a');
    expect(puts, [
      {'favorite': true},
    ]);
    expect((await db.note('a', note.id))!.syncState, 'clean');
  });
  group('lease', () {
    test('a sync waits while another process holds the lease', () async {
      expect(
        await db.holdLease('a', 'worker', const Duration(minutes: 2)),
        isTrue,
      );
      var requests = 0;
      await coordinator((r) async {
        requests++;
        return response([]);
      }).sync('a');
      expect(requests, 0);
      expect((await db.note('a', id))!.syncState, 'draft');
    });

    test('an expired lease is taken over and its write recovered', () async {
      await db.holdLease('a', 'dead worker', Duration.zero);
      await db
          .into(db.operations)
          .insert(
            OperationsCompanion.insert(
              id: 'op',
              accountId: 'a',
              noteId: id,
              revision: 2,
              kind: 'create',
              payload: '{}',
              state: const Value('sending'),
            ),
          );
      final sync = coordinator((r) async => response([]));
      await sync.recoverInterruptedWrites();
      expect((await db.note('a', id))!.syncState, 'needsDecision');
      await sync.sync('a');
      expect(await db.select(db.syncLeases).get(), isEmpty);
    });

    test('a database from schema 1 gains the lease table', () async {
      final dir = await Directory.systemTemp.createTemp('ownnotes-schema-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/notes.sqlite');
      final first = NotesDatabase(NativeDatabase(file));
      await first.customStatement('DROP TABLE sync_leases');
      await first.customStatement('ALTER TABLE local_notes DROP COLUMN kind');
      await first.customStatement(
        'ALTER TABLE local_notes DROP COLUMN dav_path',
      );
      await first.customStatement('DROP TABLE sync_statuses');
      await first.customStatement('DROP TABLE recovery_copies');
      for (final c in ['delete_error', 'unreadable', 'missing_since']) {
        await first.customStatement('ALTER TABLE local_notes DROP COLUMN $c');
      }
      await first.customStatement(
        'ALTER TABLE local_notes DROP COLUMN shared_with_me',
      );
      await first.customStatement(
        'ALTER TABLE local_notes DROP COLUMN shared_by_me',
      );
      await first.customStatement('DROP TABLE pull_checkpoints');
      await first.customStatement(
        'ALTER TABLE local_notes DROP COLUMN remote_path',
      );
      await first.customStatement(
        'ALTER TABLE accounts DROP COLUMN certificate_fingerprint',
      );
      await first.customStatement(
        'ALTER TABLE local_notes DROP COLUMN upload_problem',
      );
      await first.customStatement('PRAGMA user_version = 1');
      await first.close();
      final upgraded = NotesDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      expect(await upgraded.select(upgraded.syncLeases).get(), isEmpty);
    });
  });
  group('rejected update', () {
    Future<LocalNote> edited() async {
      await db.markDeleted('a', id);
      await db.applyPull('a', 0, [parseNote(remote(60))]);
      final note = await (db.select(
        db.localNotes,
      )..where((n) => n.remoteId.equals(60))).getSingle();
      await db.saveDraft(
        accountId: 'a',
        id: note.id,
        revision: note.revision,
        title: 'Title',
        content: 'changed',
        category: '',
        favorite: false,
      );
      return note;
    }

    test('a locked file leaves the note queued with a reason', () async {
      final note = await edited();
      final sync = coordinator((r) async {
        if (r.method == 'PUT') {
          return http.Response('{"errorType":"Exception"}', 423);
        }
        if (r.url.path.endsWith('/60')) return response(remote(60));
        return response([remote(60)]);
      });
      await sync.sync('a');
      final stored = (await db.note('a', note.id))!;
      expect(stored.syncState, 'draft');
      expect(stored.content, 'changed');
      expect(sync.problem('a'), 'locked');
      expect(stored.uploadProblem, 'locked');
      expect(stored.canCopyLockedUpload, isFalse);
      expect((await db.syncStatus('a')).downloadProblem, isNull);
      await expectLater(NoteRecovery(db).copyAsNew(stored), throwsStateError);
    });

    test(
      'repeated verified locks wait for consent and upload only the copy',
      () async {
        final initial = await edited();
        final original = remote(60);
        final notes = [original];
        var copies = 0;
        var writesToOriginal = 0;
        final sync = coordinator((r) async {
          if (r.method == 'PUT') {
            writesToOriginal++;
            return http.Response('', 423);
          }
          if (r.method == 'POST') {
            copies++;
            final payload = jsonDecode(r.body) as Map<String, Object?>;
            final created = {
              ...remote(61),
              'title': 'Title (2)',
              'content': payload['content']!,
            };
            notes.add(created);
            return response(created);
          }
          return response(r.url.path.endsWith('/60') ? original : notes);
        });
        await sync.sync('a');
        await sync.sync('a');
        await sync.sync('a');
        final locked = (await db.note('a', initial.id))!;
        expect(locked.canCopyLockedUpload, isTrue);
        expect(copies, 0);
        expect(await db.watchNotes('a').first, hasLength(1));
        final copyId = await NoteRecovery(db).copyAsNew(locked);
        await expectLater(NoteRecovery(db).copyAsNew(locked), throwsStateError);
        expect((await db.note('a', initial.id))!.content, 'local');
        expect((await db.note('a', copyId))!.content, 'changed');
        await sync.sync('a');
        expect(writesToOriginal, 3);
        expect(copies, 1);
        expect((await db.note('a', initial.id))!.remoteId, 60);
        expect((await db.note('a', copyId))!.remoteId, 61);
        expect((await db.syncStatus('a')).pendingUploads, 0);
        expect(notes.map((n) => n['content']), ['local', 'changed']);
      },
    );

    test(
      'a different rejection resets the lock count and unlocking uses the original',
      () async {
        final initial = await edited();
        var status = 423;
        var copies = 0;
        var original = remote(60);
        final sync = coordinator((r) async {
          if (r.method == 'POST') copies++;
          if (r.method == 'PUT') {
            if (status != 200) return http.Response('', status);
            original = {...original, 'content': 'changed', 'etag': 'accepted'};
            return response(original);
          }
          return response(r.url.path.endsWith('/60') ? original : [original]);
        });
        for (final code in [423, 507, 423]) {
          status = code;
          await sync.sync('a');
          final current = (await db.note('a', initial.id))!;
          expect(current.canCopyLockedUpload, isFalse);
          expect(
            current.uploadProblem,
            code == 507 ? 'storage_full' : 'locked',
          );
        }
        await sync.sync('a');
        final stale = (await db.note('a', initial.id))!;
        expect(stale.canCopyLockedUpload, isTrue);
        status = 200;
        await sync.sync('a');
        await expectLater(NoteRecovery(db).copyAsNew(stale), throwsStateError);
        final accepted = (await db.note('a', initial.id))!;
        expect(accepted.uploadProblem, isNull);
        expect(accepted.syncState, 'clean');
        expect(accepted.remoteId, 60);
        expect(accepted.content, 'changed');
        expect(copies, 0);
      },
    );

    test(
      'copy cannot race an in-flight PUT or an edit during that PUT',
      () async {
        final initial = await edited();
        var puts = 0;
        final sending = Completer<void>();
        final release = Completer<void>();
        final sync = coordinator((r) async {
          if (r.method == 'PUT') {
            if (++puts == 3) {
              sending.complete();
              await release.future;
            }
            return http.Response('', 423);
          }
          return response(
            r.url.path.endsWith('/60') ? remote(60) : [remote(60)],
          );
        });
        await sync.sync('a');
        await sync.sync('a');
        final locked = (await db.note('a', initial.id))!;
        final work = sync.sync('a');
        await sending.future;
        await expectLater(NoteRecovery(db).copyAsNew(locked), throwsStateError);
        await db.saveDraft(
          accountId: 'a',
          id: locked.id,
          revision: locked.revision,
          title: locked.title,
          content: 'new text',
          category: '',
          favorite: false,
        );
        final editing = (await db.note('a', initial.id))!;
        await expectLater(
          NoteRecovery(db).copyAsNew(editing),
          throwsStateError,
        );
        release.complete();
        await work;
        await expectLater(NoteRecovery(db).copyAsNew(locked), throwsStateError);
        final current = (await db.note('a', initial.id))!;
        final copy = await NoteRecovery(db).copyAsNew(current);
        expect((await db.note('a', copy))!.content, 'new text');
      },
    );

    test(
      'a 423 with divergent readback never authorizes a locked copy',
      () async {
        final initial = await edited();
        var verified = true;
        final sync = coordinator((r) async {
          if (r.method == 'PUT') return http.Response('', 423);
          final other = {...remote(60), 'content': 'different server text'};
          return response(
            r.url.path.endsWith('/60')
                ? (verified ? remote(60) : other)
                : [remote(60)],
          );
        });
        await sync.sync('a');
        verified = false;
        await sync.sync('a');
        final stored = (await db.note('a', initial.id))!;
        expect(stored.canCopyLockedUpload, isFalse);
        expect(stored.content, 'changed');
        expect(stored.syncState, 'needsDecision');
        expect(await NoteRecovery(db).reason(stored), 'write_outcome_unknown');
      },
    );

    test('an update applied before the error is accepted', () async {
      final note = await edited();
      final applied = {...remote(60), 'etag': 'etag2', 'content': 'changed'};
      await coordinator((r) async {
        if (r.method == 'PUT') return http.Response('', 500);
        if (r.url.path.endsWith('/60')) return response(applied);
        return response([applied]);
      }).sync('a');
      expect((await db.note('a', note.id))!.syncState, 'clean');
    });

    test('a note that became read-only asks for a decision', () async {
      final note = await edited();
      await coordinator((r) async {
        if (r.method == 'PUT') return http.Response('', 403);
        final readonly = {...remote(60), 'readonly': true};
        return response(r.url.path.endsWith('/60') ? readonly : [readonly]);
      }).sync('a');
      expect((await db.note('a', note.id))!.syncState, 'needsDecision');
    });

    test('a note deleted on another phone keeps the local text', () async {
      final note = await edited();
      await coordinator((r) async {
        if (r.method == 'PUT' || r.url.path.endsWith('/60')) {
          return http.Response('', 404);
        }
        return response(<Object>[]);
      }).sync('a');
      final stored = (await db.note('a', note.id))!;
      expect(stored.syncState, 'needsDecision');
      expect(stored.content, 'changed');
      final operation = await (db.select(
        db.operations,
      )..where((o) => o.noteId.equals(note.id))).getSingle();
      expect(operation.errorCode, 'remote_deleted');
    });
  });
  test('offline edits stay drafts instead of becoming decisions', () async {
    var online = false;
    var posts = 0;
    final sync = coordinator((r) async {
      if (!online) throw Exception('no network');
      if (r.method == 'POST') {
        posts++;
        return response(remote(31));
      }
      return response(posts == 0 ? [] : [remote(31)]);
    });
    await expectLater(sync.sync('a'), throwsA(isA<NotesTransportException>()));
    expect((await db.note('a', id))!.syncState, 'draft');
    expect(await db.select(db.operations).get(), isEmpty);
    online = true;
    await sync.sync('a');
    expect(posts, 1);
    expect((await db.note('a', id))!.syncState, 'clean');
  });
  group('delete', () {
    // A synced note with remote id 40, etag "etag1".
    Future<String> synced() async {
      await db.applyPull('a', 0, [parseNote(remote(40))]);
      final rows = await (db.select(
        db.localNotes,
      )..where((n) => n.remoteId.equals(40))).get();
      return rows.single.id;
    }

    test('a never uploaded note is removed locally only', () async {
      final requests = <String>[];
      await db.markDeleted('a', id);
      await coordinator((r) async {
        requests.add(r.method);
        return response([]);
      }).sync('a');
      expect(await db.note('a', id), isNull);
      expect(requests, ['GET']);
    });

    test('an unchanged note is deleted on the server', () async {
      await db.markDeleted('a', id);
      final note = await synced();
      await db.markDeleted('a', note);
      expect(await db.watchNotes('a').first, isEmpty);
      final requests = <String>[];
      await coordinator((r) async {
        requests.add('${r.method} ${r.url.pathSegments.last}');
        if (r.method == 'GET' && r.url.pathSegments.last == '40') {
          expect(r.headers['If-None-Match'], '"etag1"');
          return http.Response('', 304);
        }
        return response([]);
      }).sync('a');
      expect(requests, contains('DELETE 40'));
      expect(await db.note('a', note), isNull);
    });

    test('a note changed on the server comes back instead', () async {
      await db.markDeleted('a', id);
      final note = await synced();
      await db.markDeleted('a', note);
      var deletes = 0;
      final changed = {...remote(40), 'etag': 'etag2', 'content': 'newer'};
      await coordinator((r) async {
        if (r.method == 'DELETE') deletes++;
        if (r.url.pathSegments.last == '40') return response(changed);
        return response([changed]);
      }).sync('a');
      expect(deletes, 0);
      final restored = (await db.note('a', note))!;
      expect(restored.syncState, 'clean');
      expect(restored.content, 'newer');
    });

    test('a note gone from the server disappears unless edited', () async {
      final gone = await synced();
      await db.applyPull('a', 0, [parseNote(remote(41))]);
      final edited = (await (db.select(
        db.localNotes,
      )..where((n) => n.remoteId.equals(41))).getSingle());
      await db.saveDraft(
        accountId: 'a',
        id: edited.id,
        revision: edited.revision,
        title: 'Title',
        content: 'kept',
        category: '',
        favorite: false,
      );
      await db.markDeleted('a', id);
      await db.census('a', await db.readEpoch('a'), {999});
      expect(await db.note('a', gone), isNull);
      expect((await db.note('a', edited.id))!.content, 'kept');
    });
  });
  test('lost CREATE response is never retried', () async {
    var creates = 0;
    Future<http.Response> handle(http.Request r) async {
      if (r.method == 'POST') {
        creates++;
        throw Exception('lost');
      }
      return response([]);
    }

    await coordinator(handle).sync('a');
    await coordinator(handle).sync('a');
    expect(creates, 1);
    expect((await db.note('a', id))!.syncState, 'needsDecision');
  });
  test('startup recovers sending operation without replay', () async {
    await db
        .into(db.operations)
        .insert(
          OperationsCompanion.insert(
            id: 'op',
            accountId: 'a',
            noteId: id,
            revision: 2,
            kind: 'create',
            payload: '{}',
            state: const Value('sending'),
          ),
        );
    var creates = 0;
    final sync = coordinator((r) async {
      if (r.method == 'POST') creates++;
      return response([]);
    });
    await sync.recoverInterruptedWrites();
    await sync.sync('a');
    expect(creates, 0);
    expect((await db.note('a', id))!.syncState, 'needsDecision');
  });
  test('CREATE binding merges already fetched remote row', () async {
    final sync = coordinator((r) async {
      if (r.method == 'POST') {
        await db.applyPull('a', 0, [parseNote(remote(17))]);
        return response(remote(17));
      }
      return response([remote(17)]);
    });
    await sync.sync('a');
    final rows = await db.select(db.localNotes).get();
    expect(rows.length, 1);
    expect(rows.single.id, id);
    expect(rows.single.syncState, 'clean');
  });
  test('late receipt cannot resurrect removed account', () async {
    final sync = coordinator((r) async {
      if (r.method != 'POST') return response([]);
      await (db.delete(db.accounts)..where((a) => a.id.equals('a'))).go();
      return response(remote(17));
    });
    await sync.sync('a');
    expect(await db.select(db.localNotes).get(), isEmpty);
    expect(await db.select(db.operations).get(), isEmpty);
  });
}
