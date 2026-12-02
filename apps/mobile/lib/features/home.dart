import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/background.dart';
import '../core/platforms.dart';
import '../data/export.dart';
import '../data/keep_import.dart';
import '../data/notes_widget.dart';
import '../data/runtime.dart';
import '../data/settings.dart';
import '../data/widgets/widget_links.dart';
import '../design/design.dart';
import '../l10n/app_localizations.dart';
import 'accounts.dart';
import 'category_panel.dart';
import 'collection/attention_view.dart';
import 'collection/editor_pane.dart';
import 'collection/note_list.dart';
import 'collection/note_index.dart';
import 'collection/pane_resize.dart';
import 'collection/notebook_actions.dart';
import 'collection/providers.dart';
import 'collection/saved_views.dart';
import 'collection/shared_text.dart';
import 'collection/sheets.dart';
import 'collection/status_area.dart';
import 'attachments/add_attachment.dart';
import 'capture/handle_captures.dart';
import '../data/attachments/providers.dart';
import 'editor.dart';
import 'editor/share_sheet.dart';
import 'templates/templates.dart';
import 'templates/templates_screen.dart';
import 'login.dart';
import 'note_rows.dart';
import 'recovery.dart';
import 'search/filter_row.dart';
import 'search/search_filters.dart';
import 'settings.dart';
import 'updates/desktop_update_widgets.dart';

part 'collection/notebook_view.dart';
part 'collection/notebook_desktop.dart';

/// Creates a note from a template or the daily note in [category] of
/// [accountId]; supplied by the writing package. Without it both create an
/// ordinary note.
typedef CreateNoteHook =
    Future<void> Function(
      BuildContext context,
      String accountId,
      String category,
    );

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, this.onCreateTemplate, this.onCreateDailyNote});

  final CreateNoteHook? onCreateTemplate;
  final CreateNoteHook? onCreateDailyNote;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String? _shown;
  String? _loadedFor;
  NoteScope _scope = NoteScope.all;
  String _category = '';
  String _subtree = '';
  String? _viewId;
  NoteFilters _filters = NoteFilters.none;
  SortMode _sort = SortMode.modified;
  String _query = '';
  bool _searching = false;
  final _searchField = TextEditingController();
  final _searchFocus = FocusNode();
  final _homeFocus = FocusNode();
  final _selected = <String>{};
  final _expandedBy = <String, Set<String>>{};
  final _viewsBy = <String, List<SavedView>>{};
  final _scroll = ScrollController();
  final _pane = EditorPaneController();
  final _editor = NotebookEditor();
  final _pins = <String, Set<String>>{};
  Future<void> _pinWrite = Future.value();
  final _widths = NotebookPanePreferences();
  final _scaffold = GlobalKey<ScaffoldState>();
  Timer? _debounce;
  Timer? _checkTimer;
  Timer? _desktopRefresh;
  Timer? _retry;
  NoteIndex? _index;
  Object? _visibleKey;
  List<NoteRow> _visible = const [];
  NotebookLayout _layout = NotebookLayout.phone;
  bool _busy = false;
  bool _checking = false;
  final _pendingSync = <String, bool>{};
  StreamSubscription<Uri?>? _widgetClicks;
  Uri? _clicked;
  final _autoSynced = <String>{};
  late final AppLifecycleListener _lifecycle;

  static const _sortKey = 'sortMode';
  static const _oldSortKey = 'sortByTitle';
  static const _viewStore = SavedViewStore();

  Set<String> get _expanded =>
      _expandedBy.putIfAbsent(_shown ?? '', () => <String>{});
  List<SavedView> get _views => _viewsBy[_shown] ?? const [];
  NotebookActions get _actions =>
      NotebookActions(ref.read(runtimeProvider).database);

  @override
  void initState() {
    super.initState();
    _loadSort();
    _widths
      ..addListener(_paneChanged)
      ..load();
    _pane.addListener(_paneChanged);
    _pane.onClosed = (id) {
      final account = _shown;
      if (account != null && mounted) _sync(account, quiet: true);
    };
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _retry?.cancel();
        // Always: an editor may have saved its last change only just now.
        syncWhenOnline().catchError((Object _) {});
      },
      onResume: () {
        final id = _shown;
        if (id != null) _sync(id, quiet: true);
        // Ticks queued by the widgets while the app was closed; send them.
        publishAllWidgets(ref.read(runtimeProvider).database).then((changed) {
          for (final account in changed) {
            if (mounted) _sync(account, quiet: true);
          }
        }).ignore();
        // iOS: the share extension leaves text in the App Group meanwhile.
        _takeShared();
        _takeQuickAction();
      },
    );
    if (isDesktopApp) {
      _desktopRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
        final id = _shown;
        if (id != null &&
            !_busy &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          _sync(id, quiet: true);
        }
      });
    }
    if (hasMobileIntegrations) {
      shareChannel.setMethodCallHandler(
        (call) => call.method == 'link' ? _takeQuickAction() : _takeShared(),
      );
    }
    if (Platform.isAndroid) {
      _widgetClicks = HomeWidget.widgetClicked.listen((uri) {
        _clicked = uri;
        _openLink(uri);
      });
    }
  }

  void _paneChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _checkTimer?.cancel();
    _desktopRefresh?.cancel();
    _retry?.cancel();
    _searchField.dispose();
    _searchFocus.dispose();
    _homeFocus.dispose();
    _scroll.dispose();
    _widths.dispose();
    _pane
      ..removeListener(_paneChanged)
      ..dispose();
    if (hasMobileIntegrations) shareChannel.setMethodCallHandler(null);
    _widgetClicks?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// Links from the home-screen widget and the launcher shortcut:
  /// `ownnotes://new` and `ownnotes://note/<local id>`.
  Future<void> _openLink(Uri? uri) async {
    final link = parseWidgetLink(uri);
    if (link == null || !mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (link is OpenAppLink) return;
    if (link is SearchLink) {
      _openSearch();
      return;
    }
    final accounts = await ref.read(accountsProvider.future);
    final wanted = switch (link) {
      NewNoteLink(:final accountId) ||
      OpenNoteLink(:final accountId) => accountId,
      _ => null,
    };
    var accountId = accounts.any((a) => a.id == wanted) ? wanted : _shown;
    if (accountId == null || !mounted) return;
    if (link is OpenNoteLink) {
      final db = ref.read(runtimeProvider).database;
      var note = await db.note(accountId, link.noteId);
      if (note == null && link.accountId == null) {
        // An old link may belong to another signed-in account.
        for (final other in accounts) {
          note = await db.note(other.id, link.noteId);
          if (note != null) break;
        }
      }
      if (note == null || !mounted) return;
      accountId = note.accountId;
    }
    if (accountId != _shown) {
      ref.read(selectedAccountIdProvider.notifier).state = accountId;
      _go(NoteScope.all);
    }
    switch (link) {
      case OpenNoteLink(:final noteId):
        await _openById(accountId, noteId);
      case NewNoteLink(:final kind):
        await _createKind(accountId, NewKind.values.byName(kind.name));
      case OpenAppLink() || SearchLink():
        break;
    }
  }

  /// iOS: a quick action or widget tap leaves its link in the Runner target.
  Future<void> _takeQuickAction() async {
    if (!Platform.isIOS) return;
    try {
      final raw = await shareChannel.invokeMethod<String>('takeLink');
      if (raw != null) await _openLink(Uri.tryParse(raw));
    } catch (_) {
      // No quick action to take.
    }
  }

  /// Content shared from other apps waits on disk until it is stored as a
  /// note; the capture screen asks for the account and destination.
  Future<void> _takeShared() async {
    if (!hasMobileIntegrations) return;
    final accountId = _shown;
    if (accountId == null || !mounted) return;
    final bool stored;
    try {
      stored = await handleIncomingCaptures(context, ref);
    } catch (_) {
      // The capture stays on disk and is offered again next time.
      return;
    }
    // A saved capture is a new local note; send it like any other edit.
    if (stored && mounted) await _sync(_shown ?? accountId, quiet: true);
  }

  Future<void> _loadSort() async {
    try {
      final prefs = SharedPreferencesAsync();
      final stored = await prefs.getString(_sortKey);
      final mode = SortMode.values.where((s) => s.name == stored).firstOrNull;
      final legacy = mode == null ? await prefs.getBool(_oldSortKey) : null;
      if (!mounted) return;
      if (mode != null) setState(() => _sort = mode);
      if (legacy == true) setState(() => _sort = SortMode.title);
    } catch (_) {
      // Preferences are a convenience; the default order still works.
    }
  }

  void _setSort(SortMode mode) {
    setState(() => _sort = mode);
    SharedPreferencesAsync().setString(_sortKey, mode.name).ignore();
  }

  /// Resets what belongs to one account and loads its device preferences.
  void _switchAccount(String id) {
    _loadedFor = id;
    _loadPins(id);
    _debounce?.cancel();
    _scope = NoteScope.all;
    _category = '';
    _subtree = '';
    _viewId = null;
    _filters = NoteFilters.none;
    _query = '';
    _searching = false;
    _searchField.clear();
    _selected.clear();
    _index = null;
    if (_pane.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pane.close());
    }
    _viewStore.load(id).then((views) {
      if (mounted) setState(() => _viewsBy[id] = views);
    });
    SharedPreferencesAsync()
        .getStringList('categoryExpanded.$id')
        .then((v) {
          if (mounted && v != null) setState(() => _expandedBy[id] = v.toSet());
        })
        .catchError((Object _) {});
  }

  void _toggleExpanded(String path) {
    final id = _shown;
    setState(
      () => _expanded.contains(path)
          ? _expanded.remove(path)
          : _expanded.add(path),
    );
    if (id != null) {
      SharedPreferencesAsync()
          .setStringList('categoryExpanded.$id', _expanded.toList())
          .ignore();
    }
  }

  /// Quiet runs are automatic (start, resume, after editing); offline is
  /// normal there, so only a manual sync reports failure. A failed run is
  /// retried while the app stays in front, so notes upload once the
  /// network is back. A manual run shows its account indicator when it
  /// lasts longer than [explicitSyncIndicatorDelay].
  Future<void> _sync(String accountId, {bool quiet = false}) async {
    _pendingSync[accountId] = !quiet || (_pendingSync[accountId] ?? false);
    if (!quiet && _checkTimer?.isActive != true) {
      _checkTimer = Timer(explicitSyncIndicatorDelay, () {
        if (mounted) setState(() => _checking = true);
      });
    }
    if (_busy) return;
    _retry?.cancel();
    setState(() => _busy = true);
    try {
      while (mounted && _pendingSync.isNotEmpty) {
        accountId = _pendingSync.keys.first;
        final relist = _pendingSync.remove(accountId)!;
        try {
          await ref.read(runtimeProvider).sync.sync(accountId, relist: relist);
          if (!mounted) return;
          try {
            await (await ref.read(
              attachmentServiceProvider.future,
            )).flush(accountId);
          } catch (_) {
            // Staged attachments stay queued for the next sync.
          }
        } catch (_) {
          if (mounted && relist) {
            showOwnSnackBar(context, AppLocalizations.of(context)!.syncFailed);
          }
        }
      }
    } finally {
      _checkTimer?.cancel();
      if (mounted) {
        setState(() {
          _busy = false;
          _checking = false;
        });
        if (ref.read(runtimeProvider).sync.problem(accountId) != null) {
          _retry = Timer(
            const Duration(seconds: 30),
            () => _sync(accountId, quiet: true),
          );
        }
      }
    }
  }

  Future<void> _edit(LocalNote note) async {
    final decision = note.syncState == 'needsDecision';
    final name = decision ? '/recovery' : '/note';
    Widget page() => decision
        ? RecoveryScreen(note: note)
        : EditorScreen(
            note: note,
            onAttach: (kind) => addAttachment(context, ref, note, kind),
            notebook: _editor,
            onSync: () => _sync(note.accountId),
            onSettings: () => _settingsFor(note.accountId),
          );
    if (_layout != NotebookLayout.phone || _pane.isOpen) {
      await _pane.open(note.id, name, (_) => page());
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: name),
        builder: (_) => page(),
      ),
    );
    if (mounted) await _sync(note.accountId, quiet: true);
  }

  Future<void> _importKeep(String accountId) async {
    final l = AppLocalizations.of(context)!;
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    try {
      final result = await importKeepTakeout(
        zipPath: path,
        database: ref.read(runtimeProvider).database,
        attachments: await ref.read(attachmentServiceProvider.future),
        accountId: accountId,
      );
      if (result.notes == 0) throw const FormatException('no_keep_notes');
      if (!mounted) return;
      showOwnSnackBar(
        context,
        l.importKeepAttachments(
          result.notes,
          result.attachments,
          result.skippedAttachments,
        ),
      );
      await _sync(accountId, quiet: true);
    } catch (_) {
      if (mounted) showOwnSnackBar(context, l.importFailed);
    }
  }

  Future<void> _create(
    String accountId, {
    String title = '',
    String content = '',
    String category = '',
    bool favorite = false,
  }) async {
    try {
      final db = ref.read(runtimeProvider).database;
      final id = await _actions.create(
        accountId,
        title: title,
        content: content,
        category: category,
        favorite: favorite,
      );
      final note = await db.note(accountId, id);
      if (mounted && note != null) await _edit(note);
    } catch (_) {
      if (mounted) {
        showOwnSnackBar(context, AppLocalizations.of(context)!.saveFailed);
      }
    }
  }

  /// Where a note created from the current scope goes (spec 4.2); null when
  /// the user dismissed the question of an ambiguous saved view.
  Future<({String category, bool favorite})?> _destination() async {
    final view = _views.where((v) => v.id == _viewId).firstOrNull;
    if (view != null) {
      final c = view.createCategory;
      if (c != null) return (category: c, favorite: false);
      final l = AppLocalizations.of(context)!;
      final asked = await showCategoryChooser(
        context,
        tree: _index?.tree ?? const [],
        title: l.createWhere,
      );
      return asked == null ? null : (category: asked, favorite: false);
    }
    return switch (_scope) {
      NoteScope.category => (category: _category, favorite: false),
      NoteScope.favorites => (category: '', favorite: true),
      _ => (category: '', favorite: false),
    };
  }

  Future<void> _createKind(String accountId, NewKind kind) async {
    final dest = await _destination();
    if (dest == null || !mounted) return;
    switch (kind) {
      case NewKind.note:
        await _create(
          accountId,
          category: dest.category,
          favorite: dest.favorite,
        );
      case NewKind.checklist:
        await _create(
          accountId,
          content: '- [ ] ',
          category: dest.category,
          favorite: dest.favorite,
        );
      case NewKind.template:
        final hook = widget.onCreateTemplate;
        if (hook != null) {
          await hook(context, accountId, dest.category);
          return;
        }
        final template = await showTemplatePicker(context);
        if (template == null || !mounted) return;
        final runtime = ref.read(runtimeProvider);
        final id = await createFromTemplate(
          runtime,
          accountId,
          template,
          category: dest.category.isEmpty ? null : dest.category,
        );
        await _openById(accountId, id);
      case NewKind.daily:
        final hook = widget.onCreateDailyNote;
        if (hook != null) {
          await hook(context, accountId, dest.category);
          return;
        }
        final daily = await createDailyNote(
          ref.read(runtimeProvider),
          accountId,
        );
        await _openById(accountId, daily.noteId);
    }
  }

  Future<void> _openById(String accountId, String id) async {
    final note = await ref.read(runtimeProvider).database.note(accountId, id);
    if (note != null && mounted) await _edit(note);
  }

  Future<void> _newMenu(String accountId) async {
    final kind = await showNewNoteMenu(context);
    if (kind != null && mounted) await _createKind(accountId, kind);
  }

  // Navigation within the notebook ---------------------------------------

  void _go(
    NoteScope scope, {
    String category = '',
    String? viewId,
    NoteFilters filters = NoteFilters.none,
    String query = '',
    bool keepSearch = false,
  }) {
    _debounce?.cancel();
    setState(() {
      _scope = scope;
      _category = category;
      _viewId = viewId;
      _filters = filters;
      _query = query.trim();
      _selected.clear();
      _searching = keepSearch || query.isNotEmpty;
      _searchField.text = query;
    });
    _scrollTop();
    final drawer = _scaffold.currentState;
    if (drawer != null && drawer.isDrawerOpen) drawer.closeDrawer();
  }

  void _scrollTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _viewId = null;
      });
      _scrollTop();
    });
    // The clear button follows the text at once, the filter a moment later.
    setState(() {});
  }

  void _openSearch() {
    setState(() {
      _selected.clear();
      _searching = true;
    });
    // The shortcut focus node holds focus, so the field asks for it itself.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _debounce?.cancel();
    _searchField.clear();
    setState(() {
      _searching = false;
      _query = '';
      _viewId = null;
      _filters = NoteFilters.none;
    });
    _homeFocus.requestFocus();
  }

  void _setFilters(NoteFilters filters) {
    setState(() {
      _filters = filters;
      _viewId = null;
    });
    _scrollTop();
  }

  void _escape() {
    if (_selected.isNotEmpty) {
      setState(_selected.clear);
    } else if (_searching) {
      _closeSearch();
    }
  }

  // Saved views ------------------------------------------------------------

  Future<void> _saveView() async {
    final accountId = _shown;
    if (accountId == null) return;
    final l = AppLocalizations.of(context)!;
    final name = await showNameDialog(
      context,
      title: l.saveView,
      hint: l.saveViewName,
    );
    if (name == null || !mounted) return;
    final view = SavedView(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      scope: _scope,
      category: _category,
      filters: _filters,
      query: _query,
    );
    if (_shown != accountId) return;
    final views = [..._views, view];
    setState(() {
      _viewsBy[accountId] = views;
      _viewId = view.id;
    });
    await _viewStore.save(accountId, views);
  }

  Future<void> _deleteView(SavedView view) async {
    final accountId = _shown;
    if (accountId == null) return;
    final views = [..._views]..removeWhere((v) => v.id == view.id);
    setState(() {
      _viewsBy[accountId] = views;
      if (_viewId == view.id) _viewId = null;
    });
    await _viewStore.save(accountId, views);
  }

  // Row and bulk actions ---------------------------------------------------

  void _toggleSelect(NoteRow row) {
    setState(() {
      if (!_selected.remove(row.note.id)) _selected.add(row.note.id);
    });
    if (_selected.length == 1) HapticFeedback.selectionClick();
  }

  List<NoteRow> get _selectedRows => [
    for (final r in _index?.rows ?? const <NoteRow>[])
      if (_selected.contains(r.note.id)) r,
  ];

  Future<void> _favorite(List<NoteRow> rows) async {
    final l = AppLocalizations.of(context)!;
    if (!rows.every((r) => canFavorite(r.note))) {
      showOwnSnackBar(context, l.bulkMixedFavorite);
      return;
    }
    final value = !rows.every((r) => r.note.favorite);
    final failed = await _actions.setFavorite([
      for (final r in rows) r.note,
    ], value);
    if (!mounted) return;
    setState(_selected.clear);
    if (failed.isNotEmpty) {
      showOwnSnackBar(context, l.bulkFailed(failed.length));
    }
  }

  Future<void> _move(List<NoteRow> rows) async {
    final l = AppLocalizations.of(context)!;
    final category = await showCategoryChooser(
      context,
      tree: _index?.tree ?? const [],
      title: l.moveTitle,
      current: rows.length == 1 ? rows.single.note.category : null,
    );
    if (category == null || !mounted) return;
    final failed = await _actions.move([
      for (final r in rows) r.note,
    ], category);
    if (!mounted) return;
    setState(_selected.clear);
    showOwnSnackBar(
      context,
      failed.isEmpty ? l.notesMoved(rows.length) : l.bulkFailed(failed.length),
    );
  }

  Future<void> _export(List<NoteRow> rows) async {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final notes = [for (final r in rows) r.note];
      final saved = await FilePicker.saveFile(
        fileName: 'ownnotes-export.zip',
        bytes: exportNotes(notes),
        mimeType: 'application/zip',
      );
      if (saved != null) {
        messenger.showSnackBar(
          SnackBar(content: Text(l.exportDone(notes.length))),
        );
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l.exportFailed)));
    }
    if (mounted) setState(_selected.clear);
  }

  Future<void> _delete(List<NoteRow> rows, {required bool confirm}) async {
    final l = AppLocalizations.of(context)!;
    if (confirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.bulkDeleteConfirm(rows.length)),
          content: Text(l.bulkDeleteBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(l.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(l.delete),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final open = _pane.openId;
    if (open != null && rows.any((r) => r.note.id == open)) {
      if (!await _pane.close()) return;
    }
    final result = await _actions.delete([for (final r in rows) r.note]);
    if (!mounted) return;
    setState(_selected.clear);
    final deleted = result.deleted;
    if (deleted.isEmpty) {
      showOwnSnackBar(context, l.bulkFailed(result.failed.length));
      return;
    }
    showOwnSnackBar(
      context,
      result.failed.isEmpty
          ? l.notesDeleted(deleted.length)
          : '${l.notesDeleted(deleted.length)} · '
                '${l.bulkFailed(result.failed.length)}',
      actionLabel: l.undoAction,
      onAction: () => _actions.restore(deleted),
    );
  }

  // Attention actions --------------------------------------------------------

  AttentionActions _attentionActions(String accountId) {
    final runtime = ref.read(runtimeProvider);
    Future<void> open(AttentionItem item) async {
      final note =
          item.note ??
          (item.noteId == null
              ? null
              : await runtime.database.note(accountId, item.noteId!));
      if (note != null && mounted) await _edit(note);
    }

    return AttentionActions(
      onResolve: open,
      onOpen: open,
      onRetryDeletion: (item) async {
        final id = item.noteId;
        if (id == null) return;
        try {
          await runtime.sync.retryDeletion(accountId, id);
        } catch (_) {
          // The row keeps its failure state and reason.
        }
      },
      onUndoDeletion: (item) async {
        final id = item.noteId;
        if (id != null) await runtime.database.undoDelete(accountId, id);
      },
      onRetryNote: (_) => _sync(accountId),
      onSaveCopy: (item) async {
        final note = item.note;
        if (note == null) return;
        await _actions.create(
          accountId,
          title: note.title,
          content: note.content,
          category: note.category,
        );
        if (mounted) {
          showOwnSnackBar(context, AppLocalizations.of(context)!.saved);
        }
      },
    );
  }

  // Build --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final accounts = ref.watch(accountsProvider);
    // The widget hides titles while the app lock is on.
    final locked = ref.watch(settingsProvider.select((s) => s.lock));
    final notebook = accounts.when(
      loading: () => Scaffold(body: _ListSkeleton(label: l.checkingForUpdates)),
      error: (_, _) => Scaffold(
        body: OwnStateView.error(
          title: l.loadFailed,
          actions: [
            OwnButton.primary(
              label: l.retry,
              onPressed: () => ref.invalidate(accountsProvider),
            ),
          ],
        ),
      ),
      data: (accounts) {
        final account =
            accounts
                .where((a) => a.id == ref.watch(selectedAccountIdProvider))
                .firstOrNull ??
            accounts.firstOrNull;
        _shown = account?.id;
        if (account == null) return _noAccount(l);
        if (_loadedFor != account.id) _switchAccount(account.id);
        if (_autoSynced.add(account.id)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _sync(account.id, quiet: true);
            _takeShared();
            _takeQuickAction();
            if (Platform.isAndroid) {
              // The activity keeps a link that came while Flutter started;
              // one the stream already delivered is not opened twice.
              HomeWidget.initiallyLaunchedFromHomeWidget().then((uri) {
                if (uri != _clicked) _openLink(uri);
              });
            }
          });
        }
        return _screen(account, accounts, locked, l);
      },
    );
    return DesktopUpdateHost(prepare: _pane.close, child: notebook);
  }

  void _setPins(String accountId, Set<String> pins) =>
      setState(() => _pins[accountId] = pins);

  void _setSubtree(String path) => setState(() => _subtree = path);
  void _clearSelection() => setState(_selected.clear);

  void _clearQuery() {
    _debounce?.cancel();
    _searchField.clear();
    setState(() {
      _query = '';
      _viewId = null;
    });
    _scrollTop();
  }

  /// "Select notes" from the menu enters selection mode on the first row.
  void _selectFirst() {
    final first = _visible.firstOrNull;
    if (first != null) setState(() => _selected.add(first.note.id));
  }

  Future<void> _sortSheet() => showSortFilterSheet(
    context,
    sort: _sort,
    filters: _filters,
    onChanged: (sort, filters) {
      _setSort(sort);
      _setFilters(filters);
    },
    onSaveView: _saveView,
  );

  /// Rows are rebuilt only when the notes list changes, not on every build;
  /// that is also the one place the home-screen widget gets its data.
  NoteIndex _indexFor(
    String accountId,
    List<LocalNote> notes,
    bool locked,
    AppLocalizations l,
  ) {
    final old = _index;
    if (old != null &&
        old.accountId == accountId &&
        identical(old.notes, notes) &&
        old.locked == locked &&
        old.language == l.localeName) {
      return old;
    }
    final index = NoteIndex.build(
      accountId: accountId,
      notes: notes,
      locked: locked,
      language: l.localeName,
      previousIndex: old,
    );
    publishNotesWidget(
      accountId,
      notes,
      locked: locked,
      untitled: l.untitled,
      language: l.localeName,
      database: ref.read(runtimeProvider).database,
    );
    return _index = index;
  }

  List<NoteRow> _visibleRows(
    NoteIndex index,
    NoteScope scope,
    AppLocalizations l,
  ) {
    final pins = _pins[index.accountId];
    final key = (index, scope, _category, _filters, _query, _sort, pins);
    if (_visibleKey == key) return _visible;
    _visibleKey = key;
    final sorted = selectRows(
      index.rows,
      scope: scope,
      category: _category,
      filters: _filters,
      query: _query,
      sort: _sort,
      untitled: l.untitled,
    );
    if (pins == null || pins.isEmpty) return _visible = sorted;
    return _visible = [
      for (final row in sorted)
        if (pins.contains(row.note.id)) row,
      for (final row in sorted)
        if (!pins.contains(row.note.id)) row,
    ];
  }
}
