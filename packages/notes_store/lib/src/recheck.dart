part of 'sync.dart';

extension _RecheckUncertainUpdates on SyncCoordinator {
  Future<void> _recheckUncertainUpdates(
    Account clientAccount,
    NotesClient client,
  ) async {
    final accountId = clientAccount.id;
    final operations =
        await (database.select(database.operations)..where(
              (o) =>
                  o.accountId.equals(accountId) &
                  o.kind.equals('update') &
                  o.state.equals('needsDecision') &
                  o.errorCode.isIn([
                    'write_outcome_unknown',
                    'interrupted_write',
                    'receipt_differs_from_intent',
                  ]),
            ))
            .get();
    for (final operation in operations) {
      final Object? payload;
      try {
        payload = jsonDecode(operation.payload);
      } on FormatException {
        continue;
      }
      if (payload is! Map<String, Object?>) continue;
      final remoteId = payload['remoteId'];
      if (remoteId is! int || remoteId <= 0) continue;
      final account = await database.account(accountId);
      if (account == null ||
          clientAccount.copyWith(mutationEpoch: account.mutationEpoch) !=
              account) {
        return;
      }
      final before = await _candidate(operation, remoteId);
      if (before == null) continue;
      await _keepLease(accountId);
      final NoteReadResult read;
      try {
        read = await client.get(remoteId);
      } on NotesHttpException catch (error) {
        if (error.statusCode == 401) rethrow;
        // A failed read is no evidence about the original write.
        continue;
      } on NotesProtocolException {
        continue;
      }
      if (read is! RemoteNote || read.id != remoteId) continue;
      final remote = read;
      final intent = payload;
      await database.transaction(() async {
        if (await database.account(accountId) != account) return;
        final current = await _candidate(operation, remoteId);
        if (current == null ||
            !before.comparisons.containsAll(current.comparisons) ||
            _baseVersion(before.note) != _baseVersion(current.note)) {
          return;
        }
        await _keepLease(accountId);
        final confirmed = await _receipt(
          operation,
          remote,
          intent,
          expectedState: 'needsDecision',
          readback: true,
        );
        if (confirmed ||
            !_unchangedUpdateBase(operation, intent, current.note, remote)) {
          return;
        }
        // The original conditional update did not change this version.
        // Leave any later local edits for a new conditional PUT next pass.
        await (database.update(
          database.operations,
        )..where((o) => o.id.equals(operation.id))).write(
          const OperationsCompanion(
            state: Value('dismissed'),
            errorCode: Value('not_applied_verified'),
          ),
        );
        await (database.update(database.localNotes)
              ..where((n) => n.id.equals(current.note.id)))
            .write(const LocalNotesCompanion(syncState: Value('draft')));
        await (database.update(
          database.accounts,
        )..where((a) => a.id.equals(accountId))).write(
          AccountsCompanion(mutationEpoch: Value(account.mutationEpoch + 1)),
        );
      });
    }
  }

  Future<({LocalNote note, Set<String> comparisons})?> _candidate(
    Operation operation,
    int remoteId,
  ) async {
    final current = await database.note(operation.accountId, operation.noteId);
    if (current == null ||
        current.kind != 'note' ||
        current.sharedWithMe == true ||
        current.remoteId != remoteId ||
        current.syncState != 'needsDecision' ||
        current.revision < operation.revision ||
        current.unreadable == true ||
        current.missingSince != null) {
      return null;
    }
    final open =
        await (database.select(database.operations)..where(
              (o) =>
                  o.noteId.equals(current.id) &
                  o.state.isNotIn(['done', 'dismissed']),
            ))
            .get();
    if (open.length != 1 || open.single != operation) return null;
    // Opening the comparison saves the originals. Only a saved result
    // represents ongoing user work that can survive a restart.
    final copies = database.recoveryCopies;
    final rows =
        await (database.selectOnly(copies)
              ..addColumns([copies.id, copies.kind])
              ..where(
                copies.noteId.equals(current.id) &
                    (copies.kind.equals('result') |
                        copies.reason.equals('compared')),
              ))
            .get();
    final comparisons = <String>{};
    for (final row in rows) {
      if (row.read(copies.kind) == 'result') return null;
      comparisons.add(row.read(copies.id)!);
    }
    return (note: current, comparisons: comparisons);
  }

  (String?, String?, String?, String?, bool?) _baseVersion(LocalNote note) => (
    note.etag,
    note.baseTitle,
    note.baseContent,
    note.baseCategory,
    note.baseFavorite,
  );

  bool _unchangedUpdateBase(
    Operation operation,
    Map<String, Object?> intent,
    LocalNote note,
    RemoteNote remote,
  ) {
    // A mismatching direct receipt may already have replaced the original base.
    // The Notes client validates the remote JSON tag as a strong, bare ETag.
    if (operation.errorCode == 'receipt_differs_from_intent' ||
        note.readonly ||
        remote.readonly ||
        remote.etag != intent['etag'] ||
        _baseVersion(note) !=
            (
              remote.etag,
              remote.title,
              remote.content,
              remote.category,
              remote.favorite,
            )) {
      return false;
    }
    final fields = intent['fields'];
    final base = <String, Object>{
      'title': remote.title,
      'content': remote.content,
      'category': remote.category,
      'favorite': remote.favorite,
    };
    if (fields is! Map<String, Object?> ||
        fields.isEmpty ||
        !fields.keys.every(base.containsKey)) {
      return false;
    }
    for (final field in base.entries) {
      final value = intent[field.key];
      if (field.key == 'favorite' ? value is! bool : value is! String) {
        return false;
      }
      if (fields.containsKey(field.key)) {
        if (fields[field.key] != value || value == field.value) return false;
      } else if (value != field.value) {
        return false;
      }
    }
    return true;
  }
}
