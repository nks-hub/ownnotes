import 'package:notes_collab/notes_collab.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';

/// Applies the local edit to the saved snapshot before incorporating newer
/// Yjs steps, so concurrent edits address the same original document.
Future<CollaborativeWriteResult> writeCollaboratively({
  required Account account,
  required NotesClient client,
  required int remoteId,
  required String baseMarkdown,
  required String editedMarkdown,
  required Future<void> Function() keepLease,
}) async {
  TextSession? session;
  CollabDocument? document;
  var sent = false;
  try {
    await keepLease();
    final opened = session = await client.openTextSession(remoteId);
    if (opened.readOnly) return const CollaborativeConflict();
    final initial = opened.initialContent;
    if (initial == null && opened.initialState == null) {
      return const CollaborativeDeferred('server');
    }
    final doc = document = await CollabDocument.open(
      markdown: initial ?? baseMarkdown,
      state: opened.initialState,
    );
    final original = doc.markdown;
    final target = initial == baseMarkdown && opened.initialState == null
        ? editedMarkdown
        : mergeCollaborativeText(baseMarkdown, editedMarkdown, original);
    if (target == null) return const CollaborativeConflict();
    final local = target == original ? null : await doc.edit(target);
    var version = opened.initialVersion;

    Future<void> receive(TextChanges changes) async {
      for (final update in changes.updates) {
        await doc.apply(update);
      }
      version = changes.version;
    }

    Future<bool> catchUp() async {
      TextChanges page;
      do {
        await keepLease();
        page = await opened.sync(version);
        if (page.readOnly == true) return false;
        await receive(page);
      } while (page.hasMore);
      return true;
    }

    if (!await catchUp()) return const CollaborativeConflict();
    if (local != null && local.isNotEmpty) {
      // Check that all referenced updates have arrived before publishing ours.
      await doc.state;
      await keepLease();
      sent = true;
      final response = await opened.push(version, [local]);
      await receive(response);
    }
    // A competing save may have won. Observe its steps before the retry.
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!await catchUp()) {
        return sent
            ? const CollaborativeUncertain()
            : const CollaborativeConflict();
      }
      final merged = doc.markdown;
      final state = await doc.state;
      await keepLease();
      sent = true;
      if (await opened.save(version, markdown: merged, documentState: state)) {
        return CollaborativeSaved(merged);
      }
    }
    return const CollaborativeUncertain();
  } on UnsupportedCollabMarkdown {
    return sent
        ? const CollaborativeUncertain()
        : const CollaborativeUnavailable();
  } on NotesHttpException catch (error) {
    if (sent) return const CollaborativeUncertain();
    return switch (error.statusCode) {
      404 ||
      405 ||
      501 when session == null => const CollaborativeUnavailable(),
      401 => const CollaborativeDeferred('auth'),
      403 || 409 => const CollaborativeConflict(),
      423 => const CollaborativeDeferred('locked'),
      _ => const CollaborativeDeferred('server'),
    };
  } on NotesTransportException {
    return sent
        ? const CollaborativeUncertain()
        : const CollaborativeDeferred('offline');
  } on Object {
    return sent
        ? const CollaborativeUncertain()
        : const CollaborativeDeferred('server');
  } finally {
    try {
      await document?.dispose();
    } finally {
      // A failed close must not replay edits already accepted by the server.
      if (session != null) await session.close().catchError((Object _) {});
    }
  }
}
