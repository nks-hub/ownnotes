import 'dart:convert';
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

import 'shared_sync_test.dart' show FakeServer;
import 'sync_test.dart' show remote, response;

void main() {
  late NotesDatabase db;
  late Map<String, Object> file;
  late String id;
  late List<Map<String, Object?>> patches;
  late List<String?> tags;
  late bool lockPut, readOffline;
  final base = ServerBase.parse('https://cloud.test');

  setUp(() async {
    db = NotesDatabase(NativeDatabase.memory());
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'a',
            server: base.toString(),
            loginName: 'user',
            credentialRef: 'ref',
          ),
        );
    file = {...remote(17), 'content': 'abcd'};
    await db.applyPull('a', 0, [parseNote(file)]);
    id = (await db.select(db.localNotes).getSingle()).id;
    patches = [];
    tags = [];
    lockPut = false;
    readOffline = false;
  });
  tearDown(() => db.close());

  Future<LocalNote> note() async => (await db.note('a', id))!;
  Future<void> edit(String text, {String? title}) async {
    final row = await note();
    await db.saveDraft(
      accountId: 'a',
      id: id,
      revision: row.revision,
      title: title ?? row.title,
      content: text,
      category: row.category,
      favorite: row.favorite,
    );
  }

  SyncCoordinator coordinator(CollaborativeWrite write) {
    final wire = MockClient((r) async {
      if (!r.url.path.endsWith('/17')) return response([file]);
      if (r.method == 'GET') {
        if (readOffline) throw http.ClientException('offline');
        return response(file);
      }
      expect(r.method, 'PUT');
      final patch = jsonDecode(r.body) as Map<String, Object?>;
      patches.add(patch);
      tags.add(r.headers['If-Match']);
      if (lockPut) return http.Response('', 423);
      expect(r.headers['If-Match'], '"${file['etag']}"');
      file = {
        ...file,
        ...patch.cast<String, Object>(),
        'etag': 'etag${patches.length + 10}',
      };
      return response(file);
    });
    return SyncCoordinator(
      db,
      (_) async => NotesClient(
        base: base,
        transport: wire,
        loginName: 'user',
        appPassword: 'test',
      ),
      collaborativeWrite: write,
    );
  }

  Future<void> share() => db.recordOutgoingSharing('a', 17, true);

  test(
    'a collaborative receipt preserves typing and remote edits on the same line',
    () async {
      await share();
      await edit('aBcd');
      await coordinator(({
        required account,
        required client,
        required remoteId,
        required baseMarkdown,
        required editedMarkdown,
        required keepLease,
      }) async {
        expect(
          (account.id, remoteId, baseMarkdown, editedMarkdown),
          ('a', 17, 'abcd', 'aBcd'),
        );
        await keepLease();
        await edit('aBcd!');
        file = {...file, 'content': 'aBcD', 'etag': 'merged'};
        return const CollaborativeSaved('aBcD');
      }).sync('a');
      final row = await note();
      expect(
        (row.content, row.baseContent, row.etag, row.syncState),
        ('aBcD!', 'aBcD', 'merged', 'draft'),
      );
      expect(patches, isEmpty);
    },
  );

  test(
    'mixed changes send only metadata by Notes with the readback etag',
    () async {
      await share();
      await edit('text', title: 'Renamed');
      await coordinator(({
        required account,
        required client,
        required remoteId,
        required baseMarkdown,
        required editedMarkdown,
        required keepLease,
      }) async {
        file = {...file, 'content': 'merged text', 'etag': 'fromText'};
        return const CollaborativeSaved('merged text');
      }).sync('a');
      final row = await note();
      expect(patches, [
        {'title': 'Renamed'},
      ]);
      expect(tags, ['"fromText"']);
      expect(
        (row.title, row.content, row.syncState),
        ('Renamed', 'merged text', 'clean'),
      );
    },
  );

  test('an unshared update tries Text after a confirmed lock', () async {
    lockPut = true;
    await edit('change');
    var calls = 0;
    final sync = coordinator(({
      required account,
      required client,
      required remoteId,
      required baseMarkdown,
      required editedMarkdown,
      required keepLease,
    }) async {
      calls++;
      file = {...file, 'content': editedMarkdown, 'etag': 'updated'};
      return CollaborativeSaved(editedMarkdown);
    });
    await sync.sync('a');
    expect(calls, 0);
    expect((await note()).uploadProblem, 'locked');
    await sync.sync('a');
    expect(calls, 1);
    expect(patches, hasLength(1));
    expect((await note()).syncState, 'clean');
  });

  test('only proven unavailability falls back to conditional update', () async {
    await share();
    await edit('fallback');
    await coordinator(
      ({
        required account,
        required client,
        required remoteId,
        required baseMarkdown,
        required editedMarkdown,
        required keepLease,
      }) async => const CollaborativeUnavailable(),
    ).sync('a');
    expect(patches, [
      {'content': 'fallback'},
    ]);
    expect(tags, ['"etag1"']);
    expect((await note()).syncState, 'clean');
  });

  test(
    'a saved session survives offline readback and restart without resending',
    () async {
      await share();
      await edit('edit');
      var calls = 0;
      Future<CollaborativeWriteResult> writer({
        required Account account,
        required NotesClient client,
        required int remoteId,
        required String baseMarkdown,
        required String editedMarkdown,
        required Future<void> Function() keepLease,
      }) async {
        calls++;
        readOffline = true;
        return const CollaborativeSaved('merged');
      }

      await coordinator(writer).sync('a');
      expect((await db.select(db.operations).getSingle()).kind, 'textSaved');
      final restarted = coordinator(writer);
      await restarted.recoverInterruptedWrites();
      readOffline = false;
      await restarted.sync('a');
      expect((await note()).syncState, 'sending');
      file = {...file, 'content': 'merged', 'etag': 'saved'};
      await restarted.sync('a');
      final row = await note();
      expect(
        (row.content, row.baseContent, row.etag, row.syncState),
        ('merged', 'merged', 'saved', 'clean'),
      );
      expect(calls, 1);
      expect(patches, isEmpty);
    },
  );

  for (final (original, accepted, readback, state) in [
    ('abcd', 'abXcd', 'abXcd!', 'clean'),
    ('abcd', 'abXcd', 'abcd!', 'needsDecision'),
    ('abcd', 'abXcd', 'LabXcdR', 'clean'),
    ('abcd', 'abXcd', 'LabcdR', 'needsDecision'),
    ('abc', 'abcL', 'abcLR', 'clean'),
    ('abc', 'abcL', 'abcRL', 'clean'),
    ('abc', 'abcL', 'abcR', 'needsDecision'),
  ]) {
    test(
      'a later readback must still include the accepted edit: $readback',
      () async {
        file = {...file, 'content': original, 'etag': 'before'};
        await db.applyPull('a', 0, [parseNote(file)]);
        await share();
        await edit(accepted);
        await coordinator(({
          required account,
          required client,
          required remoteId,
          required baseMarkdown,
          required editedMarkdown,
          required keepLease,
        }) async {
          expect((baseMarkdown, editedMarkdown), (original, accepted));
          file = {...file, 'content': readback, 'etag': 'later'};
          return CollaborativeSaved(accepted);
        }).sync('a');
        final row = await note();
        expect(row.syncState, state);
        expect(row.content, state == 'clean' ? readback : accepted);
        expect(patches, isEmpty);
      },
    );
  }

  for (final (name, answer, expectedState) in [
    ('uncertain', const CollaborativeUncertain(), 'needsDecision'),
    ('conflicting', const CollaborativeConflict(), 'needsDecision'),
    ('deferred', const CollaborativeDeferred('offline'), 'draft'),
  ]) {
    test('a $name edit stays local and does not issue PUT', () async {
      await share();
      await edit('draft');
      var calls = 0;
      final sync = coordinator(({
        required account,
        required client,
        required remoteId,
        required baseMarkdown,
        required editedMarkdown,
        required keepLease,
      }) async {
        calls++;
        return answer;
      });
      await sync.sync('a');
      if (expectedState == 'needsDecision') await sync.sync('a', relist: true);
      expect(calls, 1);
      expect(patches, isEmpty);
      expect(
        ((await note()).content, (await note()).syncState),
        ('draft', expectedState),
      );
    });
  }

  for (final replacePath in [false, true]) {
    test(
      'DAV collaborative readback checks the actual file ID (replaced: $replacePath)',
      () async {
        await (db.delete(db.localNotes)).go();
        final server = FakeServer();
        var calls = 0;
        final transport = MockClient((r) async {
          final res = await server.handle(r);
          if (replacePath && calls > 0 && r.method == 'PROPFIND') {
            return http.Response(
              res.body.replaceAll('>1480<', '>1481<'),
              res.statusCode,
            );
          }
          return res;
        });
        final sync = SyncCoordinator(
          db,
          (_) async => NotesClient(
            base: base,
            transport: transport,
            loginName: 'bob',
            appPassword: 'test',
          ),
          sharingFor: (_) async => SharingClient(
            base: base,
            transport: transport,
            loginName: 'bob',
            appPassword: 'test',
          ),
          collaborativeWrite:
              ({
                required account,
                required client,
                required remoteId,
                required baseMarkdown,
                required editedMarkdown,
                required keepLease,
              }) async {
                expect(remoteId, 1480);
                expect(baseMarkdown, server.content);
                expect(editedMarkdown, 'local');
                server.change('remote and local');
                calls++;
                return CollaborativeSaved(server.content);
              },
        );
        await sync.sync('a');
        id = (await db.select(db.localNotes).getSingle()).id;
        await edit('local');
        await sync.sync('a');
        expect(calls, 1);
        expect(server.requests.where((r) => r.startsWith('PUT ')), isEmpty);
        final row = await note();
        expect(row.syncState, replacePath ? 'needsDecision' : 'clean');
        expect(row.content, replacePath ? 'local' : 'remote and local');
        if (!replacePath) expect(row.etag, server.etag);
      },
    );
  }
}
