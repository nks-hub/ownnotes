part of 'sync.dart';

/// The Text client renews the lease before sending and during long exchanges.
typedef CollaborativeWrite =
    Future<CollaborativeWriteResult> Function({
      required Account account,
      required NotesClient client,
      required int remoteId,
      required String baseMarkdown,
      required String editedMarkdown,
      required Future<void> Function() keepLease,
    });

sealed class CollaborativeWriteResult {
  const CollaborativeWriteResult();
}

/// The server acknowledged this merged Markdown in the original file.
final class CollaborativeSaved extends CollaborativeWriteResult {
  const CollaborativeSaved(this.markdown);
  final String markdown;
}

/// Text is unsupported and no document change was sent.
final class CollaborativeUnavailable extends CollaborativeWriteResult {
  const CollaborativeUnavailable();
}

/// The local edit cannot be applied to the session's current document.
final class CollaborativeConflict extends CollaborativeWriteResult {
  const CollaborativeConflict();
}

/// No document change was sent. The draft can be tried again.
final class CollaborativeDeferred extends CollaborativeWriteResult {
  const CollaborativeDeferred(this.reason);
  final String reason;
}

/// A document change may have reached Text without an acknowledgement.
final class CollaborativeUncertain extends CollaborativeWriteResult {
  const CollaborativeUncertain();
}

extension _CollaborativeWrites on SyncCoordinator {
  Future<bool> _tryTextWrite(
    Account account,
    NotesClient client,
    Operation operation,
    Map<String, Object?> intent, {
    SharedStat? sharedStat,
    SharingClient? sharing,
  }) async {
    final write = collaborativeWrite;
    final fields = intent['fields']! as Map<String, Object?>;
    if (write == null || !fields.containsKey('content')) return false;
    final row = await database.note(account.id, operation.noteId);
    if (row == null) return true;
    final eligible =
        row.kind == 'shared' ||
        row.sharedByMe == true ||
        row.sharedWithMe == true ||
        row.uploadProblem == 'locked' ||
        row.uploadProblem == 'locked_repeated';
    if (!eligible) return false;
    if (row.readonly ||
        row.missingSince != null ||
        row.unreadable == true ||
        row.remoteId != intent['remoteId'] ||
        row.baseContent == null ||
        row.etag != intent['etag'] ||
        (sharedStat != null &&
            (sharedStat.fileId != row.remoteId || !sharedStat.writable))) {
      await _decision(
        operation,
        row.readonly ? 'remote_readonly' : 'remote_conflict',
      );
      return true;
    }

    // Only the content goes to Text. Metadata edits remain local until a
    // separate Notes update can use the tag of the saved collaborative file.
    final textIntent = <String, Object?>{
      'remoteId': row.remoteId,
      'etag': row.etag,
      'generation': account.generation,
      if (row.kind == 'shared') 'path': row.davPath,
      'title': row.baseTitle ?? '',
      'category': row.baseCategory ?? '',
      'favorite': row.baseFavorite ?? false,
      'baseContent': row.baseContent,
      'content': fields['content'],
      'fields': {'content': fields['content']},
    };
    Future<int> changeKind(String from, String to, String payload) =>
        (database.update(database.operations)..where(
              (o) =>
                  o.id.equals(operation.id) &
                  o.state.equals('sending') &
                  o.kind.equals(from),
            ))
            .write(
              OperationsCompanion(kind: Value(to), payload: Value(payload)),
            );

    await _keepLease(account.id);
    // A crash cannot make the ordinary If-Match recovery replay a Text edit.
    if (await changeKind('update', 'textUpdate', jsonEncode(textIntent)) == 0) {
      return true;
    }
    Future<void> keepLease() async {
      await _keepLease(account.id);
      final live =
          await (database.select(database.operations)..where(
                (o) =>
                    o.id.equals(operation.id) &
                    o.state.equals('sending') &
                    o.kind.equals('textUpdate'),
              ))
              .getSingleOrNull();
      final current = await database.note(account.id, row.id);
      if (live == null ||
          current == null ||
          current.readonly ||
          !_sameTextTarget(current, textIntent) ||
          !const {'sending', 'draft'}.contains(current.syncState) ||
          (await database.account(account.id))?.generation !=
              account.generation) {
        throw StateError('text_operation_changed');
      }
    }

    CollaborativeWriteResult result;
    try {
      await keepLease();
      result = await write(
        account: account,
        client: client,
        remoteId: row.remoteId!,
        baseMarkdown: row.baseContent!,
        editedMarkdown: fields['content']! as String,
        keepLease: keepLease,
      );
    } catch (_) {
      result = const CollaborativeUncertain();
    }
    await _keepLease(account.id);
    if ((await database.account(account.id))?.generation !=
        account.generation) {
      await _decision(operation, 'write_outcome_unknown');
      return true;
    }
    switch (result) {
      case CollaborativeUnavailable():
        return await changeKind('textUpdate', 'update', operation.payload) == 0;
      case CollaborativeConflict():
        await _decision(operation, 'remote_conflict');
      case CollaborativeDeferred(:final reason):
        const reasons = {'offline', 'auth', 'locked', 'storage_full', 'server'};
        await _requeue(
          operation,
          reasons.contains(reason) ? reason : 'server',
          confirmedLock:
              reason == 'locked' && row.uploadProblem == 'locked_repeated',
        );
      case CollaborativeUncertain():
        await _decision(operation, 'write_outcome_unknown');
      case CollaborativeSaved(:final markdown):
        textIntent['confirmed'] = markdown;
        textIntent['savedAt'] = DateTime.now().millisecondsSinceEpoch;
        final payload = jsonEncode(textIntent);
        if (await changeKind('textUpdate', 'textSaved', payload) > 0) {
          await _confirmText(
            account,
            client,
            operation.copyWith(kind: 'textSaved', payload: payload),
            textIntent,
            sharing: sharing,
          );
        }
    }
    return true;
  }

  /// A confirmed Text edit can outlive a network failure or process restart.
  /// Retry only the read so the collaborative change is never applied twice.
  Future<void> _confirmSavedText(Account account, NotesClient client) async {
    final saved =
        await (database.select(database.operations)..where(
              (o) =>
                  o.accountId.equals(account.id) &
                  o.kind.equals('textSaved') &
                  o.state.equals('sending'),
            ))
            .get();
    for (final operation in saved) {
      await _confirmText(
        account,
        client,
        operation,
        jsonDecode(operation.payload) as Map<String, Object?>,
      );
    }
  }

  bool _sameTextTarget(LocalNote row, Map<String, Object?> intent) =>
      row.remoteId == intent['remoteId'] &&
      row.etag == intent['etag'] &&
      row.baseContent == intent['baseContent'] &&
      row.kind == (intent.containsKey('path') ? 'shared' : 'note') &&
      (row.kind != 'shared' || row.davPath == intent['path']);

  Future<void> _confirmText(
    Account account,
    NotesClient client,
    Operation operation,
    Map<String, Object?> intent, {
    SharingClient? sharing,
  }) async {
    await _keepLease(account.id);
    final id = intent['remoteId']! as int;
    final row = await database.note(account.id, operation.noteId);
    if (row == null) return;
    if (account.generation != intent['generation'] ||
        !_sameTextTarget(row, intent)) {
      await _decision(operation, 'write_outcome_unknown');
      return;
    }
    final RemoteNote remote;
    try {
      if (row.kind == 'shared') {
        final dav = sharing ?? await sharingFor?.call(account);
        if (dav == null) return;
        final file = await dav.read(row.davPath!);
        final stat = await dav.stat(row.davPath!);
        if (stat.fileId != id) {
          await _decision(operation, 'remote_conflict');
          return;
        }
        // A write between GET and PROPFIND needs another consistent read.
        if (stat.etag != file.etag) return;
        remote = _sharedRemote(row.copyWith(readonly: !stat.writable), file);
      } else {
        final read = await client.get(id);
        if (read is! RemoteNote || read.id != id) {
          await _decision(operation, 'write_outcome_unknown');
          return;
        }
        remote = read;
      }
    } on NotesHttpException catch (error) {
      if (error.statusCode == 404) {
        await _decision(operation, 'remote_deleted');
      } else {
        _problems[account.id] = SyncCoordinator._reason(error);
      }
      return;
    } on NotesTransportException {
      _problems[account.id] = 'offline';
      return;
    } on NotesProtocolException {
      await _decision(operation, 'write_outcome_unknown');
      return;
    }

    final confirmed = intent['confirmed']! as String;
    if (remote.content != intent['baseContent'] &&
        remote.etag == intent['etag']) {
      await _decision(operation, 'write_outcome_unknown');
      return;
    }
    if (remote.content != confirmed) {
      // The Notes cache can still show the version from before Text saved.
      final savedAt = DateTime.fromMillisecondsSinceEpoch(
        intent['savedAt'] as int,
      );
      if (remote.etag == intent['etag'] &&
          remote.content == intent['baseContent'] &&
          DateTime.now().difference(savedAt) < const Duration(minutes: 2)) {
        return;
      }
      // A newer save may include both the acknowledged edit and another one.
      final base = intent['baseContent']! as String;
      final withoutEdit = mergeCollaborativeText(
        confirmed,
        base,
        remote.content,
      );
      // Text may order concurrent insertions at the same offset either way.
      final keepsEdit =
          withoutEdit != null &&
          (mergeCollaborativeText(base, confirmed, withoutEdit) ==
                  remote.content ||
              mergeCollaborativeText(base, withoutEdit, confirmed) ==
                  remote.content);
      if (!keepsEdit) {
        await _decision(operation, 'remote_conflict');
        return;
      }
    }
    await database.transaction(() async {
      await _keepLease(account.id);
      final fresh = await database.note(account.id, row.id);
      if (fresh == null ||
          !_sameTextTarget(fresh, intent) ||
          (await database.account(account.id))?.generation !=
              account.generation) {
        await _decision(operation, 'write_outcome_unknown');
        return;
      }
      await _receipt(operation, remote, intent, readback: true);
    });
  }
}
