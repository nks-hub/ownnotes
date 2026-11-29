import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

void main() {
  late NotesDatabase db;
  const remote = <String, Object>{
    'id': 7,
    'etag': 'same-tag',
    'title': 'Example',
    'content': 'Text',
    'category': '',
    'favorite': false,
    'readonly': false,
    'modified': 4,
  };
  Future<bool> pull([Map<String, Object> fields = const {}]) =>
      db.applyPull('a', 0, [
        parseNote({...remote, ...fields}),
      ]);
  Future<LocalNote> row() => db.select(db.localNotes).getSingle();
  Future<int> writes() async =>
      (await db.customSelect('SELECT total_changes() AS n').getSingle())
          .read<int>('n');

  setUp(() async {
    db = NotesDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'a',
            server: 'https://cloud.test',
            loginName: 'user',
            credentialRef: 'test',
          ),
        );
    await pull();
  });

  test(
    'an identical full record leaves the local revision and SQLite untouched',
    () async {
      final note = await row();
      final count = await writes();
      expect(await pull(), isTrue);
      expect(await row(), note);
      expect(await writes(), count);
    },
  );

  test(
    'a repeated unreadable result keeps the original text without a write',
    () async {
      await db.applyPull('a', 0, [const UnreadableNote(7)]);
      final count = await writes();
      final before = await row();
      await db.applyPull('a', 0, [const UnreadableNote(7)]);
      expect(await writes(), count);
      expect(await row(), before);
      expect((before.unreadable, before.content), (true, 'Text'));
    },
  );

  test('the same ETag does not hide a metadata or access change', () async {
    final original = await row();
    await pull({
      'category': 'Moved',
      'internalPath': '/Notes/Moved/Example.md',
      'modified': 5,
      'favorite': true,
      'readonly': true,
    });
    final changed = await row();
    expect(changed.revision, original.revision + 1);
    expect(
      (changed.baseCategory, changed.category, changed.remotePath),
      ('Moved', 'Moved', '/Notes/Moved/Example.md'),
    );
    expect(
      (
        changed.favorite,
        changed.baseFavorite,
        changed.readonly,
        changed.updatedAt,
      ),
      (true, true, true, 5000),
    );
  });

  test(
    'an unchanged file can return to the Notes route and regain access',
    () async {
      await db
          .update(db.localNotes)
          .write(
            const LocalNotesCompanion(
              kind: Value('shared'),
              davPath: Value('/Shared/Example.md'),
              unreadable: Value(true),
              missingSince: Value(1),
            ),
          );
      final previous = await row();
      await pull();
      final recovered = await row();
      expect(recovered.revision, previous.revision + 1);
      expect(
        (
          recovered.kind,
          recovered.davPath,
          recovered.unreadable,
          recovered.missingSince,
        ),
        ('note', null, false, null),
      );
    },
  );
}
