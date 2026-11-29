part of '../home.dart';

extension _NotebookCommands on _HomeScreenState {
  Future<void> _saveAndSyncNotebook(String accountId) async {
    if (await _editor.flush() && mounted && _shown == accountId) {
      await _sync(accountId);
    }
  }

  Future<void> _settingsFor(String accountId) async {
    final account = await ref.read(runtimeProvider).database.account(accountId);
    if (mounted && account != null && _shown == accountId) {
      _openSettings(account);
    }
  }

  Future<void> _loadPins(String accountId) async {
    if (_pins.containsKey(accountId)) return;
    try {
      final stored = await SharedPreferencesAsync().getStringList(
        'pinnedNotes.$accountId',
      );
      if (mounted && !_pins.containsKey(accountId)) {
        _setPins(accountId, {...?stored});
      }
    } catch (_) {
      // Notes remain available if preferences cannot be read.
    }
  }

  Future<void> _togglePin(LocalNote note) {
    final accountId = note.accountId;
    return _pinWrite = _pinWrite.then((_) async {
      if (!mounted || _shown != accountId) return;
      final preferences = SharedPreferencesAsync();
      final key = 'pinnedNotes.$accountId';
      try {
        final pins = {...?await preferences.getStringList(key)};
        if (!pins.remove(note.id)) pins.add(note.id);
        await preferences.setStringList(key, pins.toList());
        if (mounted) _setPins(accountId, pins);
      } catch (_) {
        if (mounted) {
          showOwnSnackBar(
            context,
            AppLocalizations.of(context)!.saveFailedTitle,
          );
        }
      }
    });
  }

  Future<void> _rowMenu(
    NoteRow row, {
    Set<RowAction>? only,
    Offset? position,
  }) async {
    final action = await showRowMenu(
      context,
      row,
      canMove: canMove(row),
      canDelete: canDelete(row.note),
      canFavorite: canFavorite(row.note),
      only: only,
      position: position,
      pinned: isDesktopApp
          ? (_pins[row.note.accountId]?.contains(row.note.id) ?? false)
          : null,
    );
    if (action == null || !mounted || _shown != row.note.accountId) return;
    switch (action) {
      case RowAction.open:
        await _edit(row.note);
      case RowAction.favorite:
        await _favorite([row]);
      case RowAction.pin:
        await _togglePin(row.note);
      case RowAction.share:
        if (await _editor.shareIfOpen(context, row.note) || !mounted) return;
        final current = await ref
            .read(runtimeProvider)
            .database
            .note(row.note.accountId, row.note.id);
        if (!mounted || current == null || current.accountId != _shown) return;
        final latest = NoteRow.of(current, row);
        await showShareSheet(
          context,
          note: current,
          title: latest.title,
          text: () => current.content,
          hasAttachments: latest.attachments,
        );
      case RowAction.move:
        await _move([row]);
      case RowAction.export:
        await _export([row]);
      case RowAction.select:
        _toggleSelect(row);
      case RowAction.delete:
        await _delete([row], confirm: isDesktopApp);
    }
  }
}
