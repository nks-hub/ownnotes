part of 'sync.dart';

extension _NoteWrite on SyncCoordinator {
  // Called without sending after a receipt to flag edits made before access changed.
  Future<Operation?> _prepareNoteWrite(
    LocalNote selected, {
    bool allowSending = true,
  }) => database.transaction(() async {
    final current = await database.note(selected.accountId, selected.id);
    if (current == null || current.syncState != 'draft') return null;
    final open =
        await (database.select(database.operations)..where(
              (o) =>
                  o.noteId.equals(current.id) &
                  o.state.isNotIn(['done', 'dismissed']),
            ))
            .get();
    if (open.isNotEmpty) return null;
    // An empty title on a stored note means "keep the server's file name"
    // (e.g. an editor opened before the CREATE receipt named the note).
    // A new one is named from its first line, as the Notes web app does.
    final title = current.title.trim().isNotEmpty
        ? current.title
        : current.remoteId != null
        ? current.baseTitle ?? ''
        : titleFromContent(current.content);
    final fields = <String, Object>{
      if (current.remoteId == null || title != current.baseTitle)
        'title': title,
      if (current.remoteId == null || current.content != current.baseContent)
        'content': current.content,
      if (current.remoteId == null || current.category != current.baseCategory)
        'category': current.category,
      if (current.remoteId == null || current.favorite != current.baseFavorite)
        'favorite': current.favorite,
    };
    final blocked = current.readonly && fields.keys.any((k) => k != 'favorite');
    if (!allowSending && !blocked) return null;
    if (fields.isEmpty) {
      await (database.update(
        database.localNotes,
      )..where((n) => n.id.equals(current.id))).write(
        const LocalNotesCompanion(
          syncState: Value('clean'),
          uploadProblem: Value(null),
        ),
      );
      return null;
    }
    final state = blocked ? 'needsDecision' : 'sending';
    final id = const Uuid().v4();
    final payload = jsonEncode({
      'remoteId': current.remoteId,
      'etag': current.etag,
      'title': title,
      'content': current.content,
      'category': current.category,
      'favorite': current.favorite,
      'fields': fields,
    });
    await database
        .into(database.operations)
        .insert(
          OperationsCompanion.insert(
            id: id,
            accountId: current.accountId,
            noteId: current.id,
            revision: current.revision,
            kind: current.remoteId == null ? 'create' : 'update',
            payload: payload,
            state: Value(state),
            errorCode: Value(blocked ? 'remote_readonly' : null),
          ),
        );
    await (database.update(
      database.localNotes,
    )..where((n) => n.id.equals(current.id))).write(
      LocalNotesCompanion(
        syncState: Value(state),
        uploadProblem: blocked ? const Value(null) : const Value.absent(),
      ),
    );
    if (blocked) return null;
    return (database.select(
      database.operations,
    )..where((o) => o.id.equals(id))).getSingle();
  });
}
