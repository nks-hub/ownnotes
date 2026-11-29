import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';

import '../../data/runtime.dart';
import '../../design/design.dart';
import '../../l10n/app_localizations.dart';

Future<void> showFileLockSheet(BuildContext context, LocalNote note) =>
    showOwnSheet<void>(
      context: Navigator.of(context, rootNavigator: true).context,
      title: AppLocalizations.of(context)!.fileLockTitle,
      builder: (_) => _FileLockSheet(note: note),
    );

enum _Problem { offline, changed, unsupported, failed }

class _FileLockSheet extends ConsumerStatefulWidget {
  const _FileLockSheet({required this.note});
  final LocalNote note;

  @override
  ConsumerState<_FileLockSheet> createState() => _FileLockSheetState();
}

class _FileLockSheetState extends ConsumerState<_FileLockSheet> {
  NoteFileLock? _state;
  _Problem? _problem;
  bool _busy = false;
  bool _readOnly = true;

  @override
  void initState() {
    super.initState();
    _request();
  }

  Future<void> _request({bool? lock}) async {
    if (_busy) return;
    final shown = _state;
    final runtime = ref.read(runtimeProvider);
    setState(() {
      _busy = true;
      _state = null;
      _problem = null;
    });
    try {
      final opened = widget.note;
      final note = await runtime.database.note(opened.accountId, opened.id);
      final id = note?.remoteId;
      if (note == null || id == null || id != opened.remoteId) {
        throw const FileLockChanged();
      }
      final account = await runtime.database.account(note.accountId);
      if (account == null) throw const FileLockChanged();
      final dav = await runtime.sharingFor(account);
      String? path;
      var readOnly = note.readonly;
      if (note.kind == 'shared') {
        path = note.davPath;
      } else {
        final remote = await (await runtime.clientFor(account)).get(id);
        if (remote is RemoteNote && remote.id == id) {
          path = remote.internalPath;
          readOnly = readOnly || remote.readonly;
        }
      }
      if (path == null ||
          (shown != null && shown.path != path && lock != null)) {
        throw const FileLockChanged();
      }
      if (!mounted) return;
      if (lock == true && readOnly) throw const FileLockChanged();
      final next = lock == null
          ? await dav.fileLock(path, id)
          : await dav.changeFileLock(shown!, lock: lock);
      if (mounted) {
        setState(() {
          _state = next;
          _readOnly = readOnly;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _problem = switch (error) {
            NotesTransportException() => _Problem.offline,
            NotesHttpException(statusCode: 405 || 501) => _Problem.unsupported,
            FileLockChanged() ||
            NotesHttpException(
              statusCode: 404 || 409 || 412 || 423,
            ) => _Problem.changed,
            _ => _Problem.failed,
          },
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = _state;
    if (_busy) return const Center(child: CircularProgressIndicator());
    final description = state == null
        ? switch (_problem) {
            _Problem.offline => l.fileLockOffline,
            _Problem.changed => l.fileLockChanged,
            _Problem.unsupported => l.fileLockUnsupported,
            _ => l.fileLockFailed,
          }
        : switch (state.kind) {
            NoteLockKind.unsupported => l.fileLockUnsupported,
            NoteLockKind.unlocked => l.fileLockFree,
            NoteLockKind.ownUser => l.fileLockMine,
            NoteLockKind.otherUser => l.fileLockUser,
            NoteLockKind.app => l.fileLockApp,
            NoteLockKind.client => l.fileLockClient,
            NoteLockKind.unknown => l.fileLockUnknown,
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: Text(description)),
        if (state?.holder case final String holder) Text(holder),
        const SizedBox(height: OwnSpace.m),
        if (state != null && (state.canUnlock || (state.canLock && !_readOnly)))
          FilledButton(
            onPressed: () => _request(lock: state.canLock),
            child: Text(state.canLock ? l.fileLockAcquire : l.fileLockRelease),
          ),
        TextButton.icon(
          onPressed: _request,
          icon: const Icon(Icons.refresh),
          label: Text(l.fileLockRefresh),
        ),
      ],
    );
  }
}
