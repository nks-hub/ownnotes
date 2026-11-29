import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notes_store/notes_store.dart';
import '../core/markdown/live_controller.dart';
import '../core/markdown/live_styling.dart';
import '../core/markdown/markdown_document.dart';
import '../core/platforms.dart';
import '../data/attachments/providers.dart';
import '../data/runtime.dart';
import '../data/settings.dart';
import '../design/design.dart';
import '../design/panel_scrollbar.dart';
import '../l10n/app_localizations.dart';
import 'checklist/checklist_screen.dart';
import 'editor/document_header.dart';
import 'editor/attachment_actions.dart';
import 'editor/edit_history.dart';
import 'editor/local_commands.dart';
import 'editor/editing_commands.dart';
import 'editor/find_bar.dart';
import 'editor/file_lock_sheet.dart';
import 'editor/format_dock.dart';
import 'editor/inline_block.dart';
import 'editor/preview_segments.dart';
import 'editor/preview.dart';
import 'editor/reference_picker.dart';
import 'editor/share_sheet.dart';
import 'editor/suggestion_controller.dart';
import 'editor/suggestion_model.dart';
import 'editor/suggestion_popup.dart';
import 'editor/suggestion_source.dart';
import 'recovery.dart';
import 'templates/templates.dart';
import 'templates/templates_screen.dart';

export '../core/markdown/live_controller.dart' show MarkdownTextController;
export 'editor/format_dock.dart' show AttachKind, AttachHandler;

part 'editor/editor_view.dart';

/// Offsets of the mark between the brackets of each task item (`- [ ]`,
/// `1. [x]`) in the order the preview shows its checkboxes. The document
/// model decides which items are tasks; an empty list means the model and the
/// preview parser disagree, and then nothing is ticked.
List<int> taskMarks(String text) => [
  for (final t in MarkdownDocument.parse(text).renderedTasks()) t.markOffset,
];

/// Offset in [source] of the text a preview tap landed on: [word] is the
/// tapped word and [around] the plain text following it. [occurrence] counts
/// equal texts before the tapped one in the preview.
int sourceOffsetFor(
  String source,
  String word,
  String around, {
  int occurrence = 0,
}) => MarkdownDocument.parse(
  source,
).offsetOfText(word, around, occurrence: occurrence);

/// Styles raw Markdown line by line; the markers stay in the text. The spans
/// always concatenate to exactly [text].
List<TextSpan> markdownSpans(
  String text,
  TextStyle base, {
  required Color dim,
  required Color accent,
  Color? codeBackground,
  bool monospace = false,
}) => buildLiveMarkdownSpans(
  text,
  base,
  LiveMarkdownStyle(
    marker: dim,
    link: accent,
    codeBackground: codeBackground ?? dim.withValues(alpha: 0.15),
    monospaceBody: monospace,
  ),
);

enum _Details { title, category }

enum _Overflow {
  details,
  favorite,
  find,
  checklist,
  attachments,
  fileLock,
  history,
  export,
  delete,
}

/// The writing screen of one note: raw Markdown with live styling, formatting
/// dock, typing suggestions, explicit preview and checklist mode.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    required this.note,
    this.onAttach,
    this.startInChecklist = false,
    this.notebook,
    this.onSync,
    this.onSettings,
    super.key,
  });
  final LocalNote note;
  final NotebookEditor? notebook;
  final Future<void> Function()? onSync;
  final VoidCallback? onSettings;

  /// Chosen in the dock's Attach menu. Null leaves the rows disabled.
  final AttachHandler? onAttach;

  /// Opens checklist mode at once (a checklist widget or "New checklist").
  /// Notes never open in it on their own.
  final bool startInChecklist;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

/// Access to the open editor when keyboard focus is in the notebook list.
class NotebookEditor {
  _EditorScreenState? _current;

  Future<bool> flush() async {
    final editor = _current;
    if (editor == null) return true;
    await editor._save();
    return editor.mounted && !editor._dirty && !editor._failed;
  }

  Future<bool> shareIfOpen(BuildContext notebookContext, LocalNote note) async {
    final editor = _current;
    if (editor == null ||
        editor.widget.note.id != note.id ||
        editor.widget.note.accountId != note.accountId) {
      return false;
    }
    await editor._openShare(notebookContext);
    return true;
  }
}

class _EditorScreenState extends ConsumerState<EditorScreen>
    with WidgetsBindingObserver {
  late final TextEditingController _title;
  late final MarkdownTextController _text;
  late final EditHistory _history;
  final _attachments = EditorAttachmentDelivery();
  late final TextEditingController _category;
  late final SuggestionController _suggest;
  final _textFocus = FocusNode();
  final _fieldKey = GlobalKey();
  final _bodyKey = GlobalKey();

  /// The note's current database row; the widget's copy is the one opened.
  late LocalNote _row;
  late final ValueNotifier<bool> _readOnlyChanges;
  bool get _readonly => _row.readonly;
  late int _revision;
  late bool _favorite;
  Timer? _debounce;
  Future<void> _tail = Future<void>.value();
  bool _dirty = false;
  bool _failed = false;
  String _failReason = 'local_write';
  bool _preview = true;
  late final InlineBlock _inline;
  bool get _writing => !_preview || _inline.range != null;
  bool _finding = false;
  final _find = TextEditingController();
  bool _allowPop = false;
  bool _external = false;
  late String _lastText;
  Future<SuggestionSource?>? _sourceFuture;

  /// The note as last saved here or taken from the database.
  late LocalNote _saved;
  StreamSubscription<List<LocalNote>>? _pulled;
  Timer? _live;

  @override
  void initState() {
    super.initState();
    widget.notebook?._current = this;
    WidgetsBinding.instance.addObserver(this);
    _title = TextEditingController(text: widget.note.title);
    _text = MarkdownTextController(text: widget.note.content);
    _category = TextEditingController(text: widget.note.category);
    _history = EditHistory(_text);
    _inline = InlineBlock(_text);
    if (_text.text.isEmpty && !widget.note.readonly) {
      _inline.open(const SourceRange(0, 0), 0);
    }
    _lastText = _text.text;
    _revision = widget.note.revision;
    _favorite = widget.note.favorite;
    _saved = widget.note;
    _row = widget.note;
    _readOnlyChanges = ValueNotifier(_row.readonly);
    _suggest = SuggestionController(
      source: _source,
      commands: const [],
      czech: false,
    );
    _textFocus.onKeyEvent = _onKey;
    _text.addListener(_textChanged);
    _pulled = ref
        .read(runtimeProvider)
        .database
        .watchNotes(widget.note.accountId)
        .listen(_takePulled);
    // Another device (or account) writing to the same note sees this one's
    // text within seconds and the other way round.
    _live = Timer.periodic(const Duration(seconds: 4), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      ref
          .read(runtimeProvider)
          .sync
          .sync(widget.note.accountId)
          .catchError((Object _) {});
    });
    if (widget.startInChecklist) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openChecklist();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final l = AppLocalizations.of(context)!;
    _suggest.czech = Localizations.localeOf(context).languageCode == 'cs';
    _suggest.commands = localEditorCommands(l);
  }

  Future<SuggestionSource?> _source() => _sourceFuture ??= () async {
    try {
      final runtime = ref.read(runtimeProvider);
      final account = await runtime.database.account(widget.note.accountId);
      if (account == null) return null;
      return await ref.read(suggestionSourceFactoryProvider)(account);
    } on Object {
      return null;
    }
  }();

  // ---- text changes ----

  void _textChanged() {
    final changed = _text.text != _lastText;
    _lastText = _text.text;
    if (changed && !_external) _changed();
    if (!_writing || _readonly) return;
    _suggest.update(_text.value, _text.document);
    if (_suggest.eagerStart != null && !_suggest.isOpen && changed) {
      _suggest.eagerStart = null;
    }
  }

  void _changed() {
    setState(() {
      _dirty = true;
      _failed = false;
    });
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _save);
  }

  TextEditingValue get _value {
    final v = _text.value;
    return v.selection.isValid
        ? v
        : v.copyWith(selection: TextSelection.collapsed(offset: v.text.length));
  }

  /// Applies [edit] to the text as one undo step and keeps the focus.
  void _apply(TextEditingValue Function(TextEditingValue) edit) {
    if (_readonly) return;
    _history.apply(edit(_value));
    _textFocus.requestFocus();
  }

  Future<void> _attach(AttachKind kind) => _attachments.insert(
    kind,
    widget.onAttach!,
    editable: () => mounted && !_readonly,
    apply: (markdown) => _apply((v) => insertAttachment(v, markdown)),
    save: _save,
  );

  void _runCommand(EditorCommand command) {
    if (_readonly || !_writing) return;
    switch (command) {
      case EditorCommand.heading1:
        _apply((v) => toggleHeading(v, 1));
      case EditorCommand.heading2:
        _apply((v) => toggleHeading(v, 2));
      case EditorCommand.heading3:
        _apply((v) => toggleHeading(v, 3));
      case EditorCommand.bold:
        _apply((v) => toggleWrap(v, '**', '**'));
      case EditorCommand.italic:
        _apply((v) => toggleWrap(v, '*', '*'));
      case EditorCommand.strike:
        _apply((v) => toggleWrap(v, '~~', '~~'));
      case EditorCommand.quote:
        _apply(toggleQuote);
      case EditorCommand.bullets:
        _apply((v) => toggleList(v, ListKind.bullet));
      case EditorCommand.numbered:
        _apply((v) => toggleList(v, ListKind.numbered));
      case EditorCommand.code:
        _apply(toggleCode);
      case EditorCommand.indent:
        _apply(indent);
      case EditorCommand.outdent:
        _apply(outdent);
      case EditorCommand.task:
        _apply(toggleTask);
      case EditorCommand.link:
        _apply(insertLink);
      case EditorCommand.mention:
        _apply((v) => insertTrigger(v, '@'));
      case EditorCommand.emoji:
        _apply((v) {
          final next = insertTrigger(v, ':');
          _suggest.eagerStart = next.selection.start - 1;
          return next;
        });
      case EditorCommand.smartPicker:
        _insertReference();
      case EditorCommand.template:
        _insertTemplate();
    }
  }

  // ---- suggestions ----

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_suggest.isOpen || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _suggest.move(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _suggest.move(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _suggest.dismiss();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _suggest.current != null) {
      if (event is KeyDownEvent) _accept(_suggest.current!);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _accept(SuggestionItem item) async {
    final state = _suggest.state;
    if (state == null) return;
    final q = state.query;
    _suggest.dismiss();
    final v = _value;
    final end = v.selection.isCollapsed && v.selection.start >= q.start
        ? v.selection.start
        : q.end;
    if (q.start >= v.text.length || end > v.text.length) return;
    switch (item.action) {
      case SuggestionAction.none:
        _apply((v) {
          final next = replaceRange(v, q.start, end, item.insert);
          return item.caretBack == 0
              ? next
              : next.copyWith(
                  selection: TextSelection.collapsed(
                    offset: next.selection.start - item.caretBack,
                  ),
                );
        });
      case SuggestionAction.template:
        final template = await showTemplatePicker(context);
        if (template == null || !mounted) return;
        _apply(
          (v) => _replaceChecked(
            v,
            q.start,
            end,
            expandTemplate(
              template.content,
              DateTime.now(),
              title: _title.text,
            ),
          ),
        );
      case SuggestionAction.reference:
        final link = await showReferencePicker(
          context,
          source: _source,
          providerId: item.id.substring('ref:'.length),
        );
        if (link == null || !mounted) return;
        _apply((v) => _replaceChecked(v, q.start, end, link));
    }
  }

  /// Replaces the typed trigger text when it is still there, otherwise
  /// inserts at the caret.
  TextEditingValue _replaceChecked(
    TextEditingValue v,
    int start,
    int end,
    String insert,
  ) {
    final intact =
        end <= v.text.length && start < end && '@:/'.contains(v.text[start]);
    return intact
        ? replaceRange(v, start, end, insert)
        : insertAtSelection(v, insert);
  }

  Future<void> _insertReference() async {
    final link = await showReferencePicker(context, source: _source);
    if (link == null || !mounted) return;
    _apply((v) => insertAtSelection(v, link));
  }

  Future<void> _insertTemplate() async {
    final template = await showTemplatePicker(context);
    if (template == null || !mounted) return;
    final content = expandTemplate(
      template.content,
      DateTime.now(),
      title: _title.text,
    );
    _apply((v) => insertAtSelection(v, content));
  }

  Rect? _caretRect() {
    final stack = _bodyKey.currentContext?.findRenderObject();
    final field = _fieldKey.currentContext?.findRenderObject();
    if (stack is! RenderBox || field == null || !stack.attached) return null;
    RenderEditable? editable;
    void visit(RenderObject o) {
      if (editable != null) return;
      if (o is RenderEditable) {
        editable = o;
        return;
      }
      o.visitChildren(visit);
    }

    visit(field);
    final e = editable;
    final sel = _inline.range == null
        ? _text.selection
        : _inline.field.selection;
    if (e == null || !e.attached || !sel.isValid || !e.hasSize) return null;
    try {
      final local = e.getLocalRectForCaret(
        TextPosition(offset: sel.extentOffset),
      );
      return MatrixUtils.transformRect(e.getTransformTo(stack), local);
    } on Object {
      return null;
    }
  }

  Widget _popup() => ListenableBuilder(
    listenable: Listenable.merge([_suggest, _text]),
    builder: (context, _) {
      final box = _bodyKey.currentContext?.findRenderObject();
      if (!_writing || !_suggest.isOpen || box is! RenderBox || !box.hasSize) {
        return const SizedBox.shrink();
      }
      final caret = _caretRect();
      final placement = placeSuggestionPopup(
        caret: caret ?? Rect.fromLTWH(0, box.size.height, 0, 0),
        area: box.size,
        items: math.max(1, _suggest.state?.items.length ?? 1),
      );
      return SuggestionPopup(
        controller: _suggest,
        placement: placement,
        onAccept: _accept,
      );
    },
  );

  // ---- preview ----

  /// Switches between the raw text and the preview.
  void _setPreview(bool value) {
    _suggest.dismiss();
    if (value) _textFocus.unfocus();
    setState(() {
      _inline.close();
      _preview = value;
      _finding = false;
    });
  }

  void _startEditing(int offset) {
    if (_readonly) return;
    final text = _text.text;
    _suggest.dismiss();
    if (_preview) {
      final blocks = buildPreviewSegments(text);
      final block =
          blocks.where((s) => s.range.end >= offset).firstOrNull ??
          blocks.lastOrNull;
      setState(
        () => _inline.open(block?.range ?? SourceRange(0, text.length), offset),
      );
    } else {
      _text.selection = TextSelection.collapsed(
        offset: offset.clamp(0, text.length),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _writing) _textFocus.requestFocus();
    });
  }

  void _replaceRange(SourceRange range, String expected, String replacement) {
    if (_readonly) return;
    final text = _text.text;
    if (range.end > text.length || range.of(text) != expected) return;
    final next = text.replaceRange(range.start, range.end, replacement);
    final caret = _text.selection.isValid
        ? _text.selection.extentOffset.clamp(0, next.length)
        : next.length;
    _history.apply(
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: caret),
      ),
    );
  }

  void _toggleFind() {
    if (_preview) _setPreview(false);
    setState(() => _finding = !_finding);
  }

  // ---- sync with the database ----

  void _takePulled(List<LocalNote> notes) {
    final note = notes.where((n) => n.id == widget.note.id).firstOrNull;
    if (note == null || !mounted) return;
    // A conflict or a permission change does not raise the revision.
    final shown =
        note.syncState != _row.syncState || note.readonly != _readonly;
    if (note.readonly) _inline.close();
    _row = note;
    _readOnlyChanges.value = note.readonly;
    if (note.revision > _revision) {
      _adopt(note);
    } else if (shown) {
      setState(() {});
    }
  }

  /// A sync changed the note while it is open: a version from another
  /// device, or that version combined with the text saved here. Whatever
  /// was typed since the last save is combined with it as well.
  void _adopt(LocalNote note) {
    String keep(String saved, String mine, String theirs) =>
        mine == saved ? theirs : mine;
    final title = keep(_saved.title, _title.text, note.title);
    final category = keep(_saved.category, _category.text, note.category);
    final old = _text.text;
    final content = mergeThreeWay(_saved.content, old, note.content);
    if (content == null) {
      // Both sides changed the same lines: nothing is combined silently.
      _conflict(note, title, category);
      return;
    }
    setState(() {
      _revision = note.revision;
      _saved = note;
      if (!_dirty) _favorite = note.favorite;
      if (_title.text != title) _title.text = title;
      if (_category.text != category) _category.text = category;
      if (old != content) {
        // The cursor stays at its text: shifted by what changed before it.
        var same = 0;
        while (same < old.length &&
            same < content.length &&
            old.codeUnitAt(same) == content.codeUnitAt(same)) {
          same++;
        }
        final at = _text.selection.extentOffset;
        _external = true;
        // Text from another device starts a new undo history: local undo
        // must not walk across it.
        _history.rebase(
          TextEditingValue(
            text: content,
            selection: TextSelection.collapsed(
              offset: at <= same
                  ? at
                  : (at + content.length - old.length).clamp(
                      same,
                      content.length,
                    ),
            ),
          ),
        );
        _external = false;
      }
      _dirty =
          title != note.title ||
          content != note.content ||
          category != note.category ||
          _favorite != note.favorite;
    });
    if (_dirty) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 350), _save);
    }
  }

  /// Keeps the typed text as the local version and hands the overlap to the
  /// user's decision; nothing is uploaded over the server's change.
  void _conflict(LocalNote note, String title, String category) {
    _debounce?.cancel();
    final content = _text.text, favorite = _favorite;
    final db = ref.read(runtimeProvider).database;
    setState(() {
      _revision = note.revision;
      _saved = note;
      _title.text = title;
      _category.text = category;
    });
    _tail = _tail.then((_) async {
      try {
        _revision = await db.saveConflict(
          accountId: widget.note.accountId,
          id: widget.note.id,
          revision: note.revision,
          title: title,
          content: content,
          category: category,
          favorite: favorite,
        );
        if (mounted) {
          setState(() {
            _failed = false;
            _dirty = _text.text != content;
            _row = _row.copyWith(syncState: 'needsDecision');
          });
        }
      } catch (_) {
        if (mounted) _fail('local_write');
      }
    });
  }

  Future<void> _openRecovery() async {
    await _save();
    final fresh = await ref
        .read(runtimeProvider)
        .database
        .note(widget.note.accountId, widget.note.id);
    if (!mounted || fresh == null) return;
    await Navigator.of(context).pushReplacement<void, void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/recovery'),
        builder: (_) => RecoveryScreen(note: fresh),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _save();
    }
  }

  // ---- saving ----

  /// Local persistence failed: the editor stays open, the failure is listed
  /// under Needs attention until a save succeeds.
  void _fail(String reason) {
    setState(() {
      _failed = true;
      _failReason = reason;
    });
    ref
        .read(runtimeProvider)
        .attention
        .reportSaveFailure(widget.note.accountId, widget.note.id, reason);
  }

  void _clearFailure() {
    ref
        .read(runtimeProvider)
        .attention
        .clearSaveFailure(widget.note.accountId, widget.note.id);
  }

  Future<void> _save() {
    _debounce?.cancel();
    // A read-only note can still save its favorite star; its text fields
    // cannot change.
    if (!_dirty) return _tail;
    final title = _title.text, content = _text.text, category = _category.text;
    final favorite = _favorite;
    final deliveries = _attachments.snapshot();
    final db = ref.read(runtimeProvider).database;
    _tail = _tail.then((_) async {
      try {
        _revision = await db.saveDraft(
          accountId: widget.note.accountId,
          id: widget.note.id,
          revision: _revision,
          title: title,
          content: content,
          category: category,
          favorite: favorite,
        );
        _saved = _saved.copyWith(
          title: title,
          content: content,
          category: category,
          favorite: favorite,
          revision: _revision,
        );
        await _attachments.saved(deliveries);
        _clearFailure();
        if (mounted) {
          setState(() {
            _failed = false;
            _dirty =
                _title.text != title ||
                _text.text != content ||
                _category.text != category ||
                _favorite != favorite;
          });
        }
      } on StateError catch (e) {
        // A sync changed the note just now; combine and save again.
        final note = e.message == 'local_revision_changed'
            ? await db.note(widget.note.accountId, widget.note.id)
            : null;
        if (!mounted) return;
        if (note != null && note.revision > _revision) {
          _adopt(note);
        } else {
          _fail(e.message);
        }
      } catch (_) {
        if (mounted) _fail('local_write');
      }
    });
    return _tail;
  }

  Future<void> _retrySave() {
    setState(() => _dirty = true);
    return _save();
  }

  Future<void> _leave() async {
    if (!_attachments.beginClosing()) return;
    try {
      await _save();
      if (_dirty && !_failed) await _save();
      if (!mounted || _failed || _dirty) return;
      if (_row.remoteId == null &&
          _title.text.trim().isEmpty &&
          _text.text.trim().isEmpty &&
          _category.text.trim().isEmpty) {
        await discardEmptyEditorDraft(ref, _row);
        if (!mounted) return;
      }
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } finally {
      if (!_allowPop) _attachments.cancelClosing();
    }
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(l.deleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _debounce?.cancel();
    _dirty = false;
    await _tail;
    try {
      await ref
          .read(runtimeProvider)
          .database
          .markDeleted(widget.note.accountId, widget.note.id);
    } catch (_) {
      if (mounted) _fail('local_write');
      return;
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    if (widget.notebook?._current == this) widget.notebook?._current = null;
    WidgetsBinding.instance.removeObserver(this);
    _pulled?.cancel();
    _readOnlyChanges.dispose();
    _live?.cancel();
    _debounce?.cancel();
    _text.removeListener(_textChanged);
    _attachments.dispose();
    _history.dispose();
    _suggest.dispose();
    _sourceFuture?.then((s) => s?.close());
    _title.dispose();
    _inline.dispose();
    _text.dispose();
    _category.dispose();
    _find.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  // ---- surfaces ----

  Future<void> _openShare([BuildContext? sheetContext]) async {
    _suggest.dismiss();
    await showShareSheet(
      sheetContext ?? context,
      note: _row,
      title: _title.text,
      text: () => _text.text,
      flush: _save,
      hasAttachments: _text.document.attachments.isNotEmpty,
    );
  }

  Future<void> _openDetails([_Details focus = _Details.title]) {
    final l = AppLocalizations.of(context)!;
    return showOwnSheet<void>(
      context: context,
      title: l.openDetails,
      fullScreen: true,
      builder: (_) => ValueListenableBuilder<bool>(
        valueListenable: _readOnlyChanges,
        builder: (_, readOnly, _) => StatefulBuilder(
          builder: (context, setSheet) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                readOnly: readOnly,
                autofocus: focus == _Details.title && !readOnly,
                textInputAction: TextInputAction.next,
                onChanged: (_) => _changed(),
                decoration: InputDecoration(
                  labelText: l.title,
                  prefixIcon: const Icon(Icons.title),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _category,
                readOnly: readOnly,
                autofocus: focus == _Details.category && !readOnly,
                onChanged: (_) => _changed(),
                decoration: InputDecoration(
                  labelText: l.category,
                  prefixIcon: const Icon(Icons.folder_outlined),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                secondary: Icon(_favorite ? Icons.star : Icons.star_border),
                title: Text(l.favorite),
                value: _favorite,
                onChanged: (v) {
                  setSheet(() => _favorite = v);
                  _changed();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAttachments() async {
    await _save();
    if (!mounted || _failed) return;
    await showEditorAttachments(context, ref, _row, _text, _history, _save);
  }

  Future<void> _openChecklist() async {
    _suggest.dismiss();
    _textFocus.unfocus();
    int? edit;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/checklist'),
        builder: (routeContext) => ValueListenableBuilder<bool>(
          valueListenable: _readOnlyChanges,
          builder: (_, readOnly, _) => ChecklistScreen(
            text: _text,
            history: _history,
            title: _title.text,
            readonly: readOnly,
            onChanged: _changed,
            onEditAt: (offset) {
              edit = offset;
              Navigator.of(routeContext).pop();
            },
          ),
        ),
      ),
    );
    final at = edit;
    if (at != null && mounted) _startEditing(at);
  }

  Future<void> _export() => ref.read(copySenderProvider)(
    title: _title.text,
    text: _text.text,
    asFile: true,
  );

  void _onOverflow(_Overflow item) {
    switch (item) {
      case _Overflow.details:
        _openDetails();
      case _Overflow.favorite:
        _favorite = !_favorite;
        _changed();
      case _Overflow.find:
        _toggleFind();
      case _Overflow.checklist:
        _openChecklist();
      case _Overflow.attachments:
        _openAttachments();
      case _Overflow.fileLock:
        showFileLockSheet(context, _row);
      case _Overflow.history:
        _openRecovery();
      case _Overflow.export:
        _export();
      case _Overflow.delete:
        _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    _text.monospace = settings.monospace;
    return LayoutBuilder(
      builder: (context, pane) => _buildEditor(context, pane, settings),
    );
  }
}
