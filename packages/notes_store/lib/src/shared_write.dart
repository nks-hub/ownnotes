part of 'sync.dart';

extension _SharedWrite on SyncCoordinator {
  /// Same states as [_push]: sending, needsDecision, or clean after the
  /// receipt, and the line merge after a rejected If-Match. Only the text is
  /// sent; a shared file cannot be renamed or moved from here.
  Future<void> _pushShared(
    Account account,
    NotesClient client,
    SharingClient sharing,
    LocalNote selected, {
    bool retry = true,
  }) async {
    // Offline this throws before an operation exists: the edit stays a draft.
    final stat = await sharing.stat(selected.davPath!);
    final operation = await database.transaction(() async {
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
      if (current.content == current.baseContent) {
        await (database.update(database.localNotes)
              ..where((n) => n.id.equals(current.id)))
            .write(const LocalNotesCompanion(syncState: Value('clean')));
        return null;
      }
      final id = const Uuid().v4();
      final blocked = current.readonly || !stat.writable;
      final state = blocked ? 'needsDecision' : 'sending';
      await database
          .into(database.operations)
          .insert(
            OperationsCompanion.insert(
              id: id,
              accountId: current.accountId,
              noteId: current.id,
              revision: current.revision,
              kind: 'update',
              payload: jsonEncode({
                'remoteId': current.remoteId,
                'etag': current.etag,
                'path': current.davPath,
                'title': current.baseTitle ?? '',
                'content': current.content,
                'category': current.baseCategory ?? '',
                'favorite': current.baseFavorite ?? false,
                'fields': {'content': current.content},
              }),
              state: Value(state),
              errorCode: Value(blocked ? 'remote_readonly' : null),
            ),
          );
      await (database.update(
        database.localNotes,
      )..where((n) => n.id.equals(current.id))).write(
        LocalNotesCompanion(syncState: Value(state), readonly: Value(blocked)),
      );
      if (blocked) return null;
      return (database.select(
        database.operations,
      )..where((o) => o.id.equals(id))).getSingle();
    });
    if (operation == null) return;
    final intent = jsonDecode(operation.payload) as Map<String, Object?>;
    if (intent['etag'] is String &&
        await _tryTextWrite(
          account,
          client,
          operation,
          intent,
          sharedStat: stat,
          sharing: sharing,
        )) {
      return;
    }
    final path = intent['path']! as String;
    final content = intent['content']! as String;
    RemoteNote result(String etag, String text) => RemoteNote(
      id: intent['remoteId']! as int,
      etag: etag,
      title: intent['title']! as String,
      content: text,
      category: intent['category']! as String,
      favorite: intent['favorite']! as bool,
      readonly: false,
      modified: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    try {
      final etag = intent['etag'];
      if (etag is! String) {
        await _decision(operation, 'missing_etag');
        return;
      }
      await _receipt(
        operation,
        result(await sharing.write(path, content, etag: etag), content),
        intent,
      );
    } on SharedConflict {
      // The file changed since it was read; 412 wrote nothing.
      final SharedFile file;
      try {
        file = await sharing.read(path);
      } catch (_) {
        await _requeue(operation, 'offline');
        return;
      }
      final current = await database.note(
        operation.accountId,
        operation.noteId,
      );
      if (current != null &&
          await _rebase(operation, _sharedRemote(current, file))) {
        if (retry) {
          await _pushShared(account, client, sharing, selected, retry: false);
        }
        return;
      }
      await _decision(operation, 'remote_conflict');
    } catch (e) {
      // A failed write can still have been applied: read the file again.
      final SharedFile file;
      try {
        file = await sharing.read(path);
      } on NotesHttpException catch (read) {
        await _decision(
          operation,
          read.statusCode == 404 ? 'remote_deleted' : 'write_outcome_unknown',
        );
        return;
      } catch (_) {
        await _decision(operation, 'write_outcome_unknown');
        return;
      }
      if (file.etag == intent['etag']) {
        await _requeue(operation, SyncCoordinator._reason(e));
      } else if (file.content == content) {
        await _receipt(operation, result(file.etag, content), intent);
      } else {
        await _decision(operation, 'write_outcome_unknown');
      }
    }
  }
}
