part of '../editor.dart';

extension _EditorView on _EditorScreenState {
  Future<void> _saveAndSync() async {
    await _save();
    if (!mounted || _dirty || _failed) return;
    final sync = widget.onSync;
    if (sync != null) return sync();
    try {
      await ref.read(runtimeProvider).sync.sync(widget.note.accountId);
    } catch (_) {
      if (mounted) {
        showOwnSnackBar(context, AppLocalizations.of(context)!.syncFailed);
      }
    }
  }

  PopupMenuItem<_Overflow> _menuItem(
    _Overflow value,
    IconData icon,
    String label, {
    bool enabled = true,
    Color? color,
  }) => PopupMenuItem(
    value: value,
    enabled: enabled,
    child: Row(
      children: [
        Icon(icon, color: enabled ? color : null),
        const SizedBox(width: 16),
        Flexible(
          child: Text(label, style: TextStyle(color: enabled ? color : null)),
        ),
      ],
    ),
  );

  List<Widget> _actions(AppLocalizations l) {
    final error = context.own.error;
    return [
      if (_inline.range != null)
        IconButton(
          tooltip: l.preview,
          icon: const Icon(Icons.check),
          onPressed: () => _setPreview(true),
        ),
      IconButton(
        tooltip: _preview ? l.edit : l.preview,
        onPressed: () => _setPreview(!_preview),
        icon: Icon(_preview ? Icons.edit_outlined : Icons.visibility_outlined),
      ),
      IconButton(
        tooltip: l.shareTitle,
        onPressed: _openShare,
        icon: Icon(
          defaultTargetPlatform == TargetPlatform.iOS ||
                  defaultTargetPlatform == TargetPlatform.macOS
              ? Icons.ios_share
              : Icons.share_outlined,
        ),
      ),
      PopupMenuButton<_Overflow>(
        tooltip: l.moreOptions,
        onSelected: _onOverflow,
        itemBuilder: (_) => [
          _menuItem(_Overflow.details, Icons.info_outline, l.openDetails),
          _menuItem(
            _Overflow.favorite,
            _favorite ? Icons.star : Icons.star_border,
            _favorite ? l.unfavorite : l.favorite,
          ),
          _menuItem(_Overflow.find, Icons.search, l.findInNote, enabled: true),
          _menuItem(_Overflow.checklist, Icons.checklist, l.openChecklist),
          _menuItem(_Overflow.attachments, Icons.attach_file, l.attachments),
          if (hasMobileIntegrations && _row.remoteId != null)
            _menuItem(_Overflow.fileLock, Icons.lock_outline, l.fileLockTitle),
          _menuItem(_Overflow.history, Icons.history, l.historyRecovery),
          _menuItem(
            _Overflow.export,
            Icons.file_download_outlined,
            l.exportNote,
          ),
          _menuItem(
            _Overflow.delete,
            Icons.delete_outline,
            l.delete,
            enabled: !_readonly,
            color: error,
          ),
        ],
      ),
    ];
  }

  Widget _appBarTitle(AppLocalizations l, {required bool keyboardOpen}) {
    if (isDesktopApp) {
      return MediaQuery(
        data: MediaQuery.of(context),
        child: ListenableBuilder(
          listenable: Listenable.merge([_title, _category]),
          builder: (context, _) => DesktopDocumentTitle(
            title: _title.text.trim(),
            category: _category.text
                .split('/')
                .where((part) => part.trim().isNotEmpty)
                .join(' / '),
            favorite: _favorite,
            onTitle: () => _openDetails(_Details.title),
            onCategory: () => _openDetails(_Details.category),
          ),
        ),
      );
    }
    final showTitle = keyboardOpen && _writing;
    final controller = showTitle ? _title : _category;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final label = showTitle
            ? (controller.text.trim().isEmpty
                  ? l.untitled
                  : controller.text.trim())
            : controller.text
                  .split('/')
                  .where((p) => p.trim().isNotEmpty)
                  .join(' / ');
        return InkWell(
          borderRadius: BorderRadius.circular(OwnShape.navItemRadius),
          onTap: () =>
              _openDetails(showTitle ? _Details.title : _Details.category),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: OwnShape.target),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  showTitle ? Icons.edit_note_rounded : Icons.folder_outlined,
                  size: 19,
                  color: context.own.accent,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label.isEmpty ? l.uncategorised : label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _banners(AppLocalizations l) {
    return Column(
      children: [
        if (_row.syncState == 'needsDecision')
          OwnBanner(
            tone: OwnTone.decision,
            message: l.decisionRequired,
            actions: [
              OwnButton.text(label: l.resolve, onPressed: _openRecovery),
            ],
          ),
        if (_readonly)
          OwnBanner(
            tone: OwnTone.info,
            icon: Icons.lock_outline,
            message: l.readonly,
          ),
        if (_failed)
          OwnBanner(
            tone: OwnTone.error,
            title: l.saveFailedTitle,
            message: _failReason == 'note_unreadable'
                ? l.noteUnreadable
                : l.saveFailed,
            actions: [
              OwnButton.text(
                label: l.retry,
                icon: Icons.refresh,
                onPressed: _retrySave,
              ),
              OwnButton.text(
                label: l.copyMarkdown,
                icon: Icons.copy,
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: _text.text)),
              ),
              OwnButton.text(
                label: l.exportDraft,
                icon: Icons.file_download_outlined,
                onPressed: _export,
              ),
            ],
          ),
      ],
    );
  }

  static SingleActivator _primary(
    LogicalKeyboardKey key, {
    bool shift = false,
  }) {
    final apple =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
    return SingleActivator(key, control: !apple, meta: apple, shift: shift);
  }

  Widget _sourceField(
    AppLocalizations l,
    AppSettings settings, {
    bool inline = false,
  }) {
    final style = LiveMarkdownMetrics.onGrid(
      settings.monospace
          ? monoTextStyle().copyWith(fontSize: settings.fontSize)
          : TextStyle(fontSize: settings.fontSize),
    );
    final controller = inline ? _inline.field : _text;
    controller.monospace = settings.monospace;

    Widget field(ScrollController? scroll) => TextField(
      key: _fieldKey,
      controller: controller,
      scrollController: scroll,
      focusNode: _textFocus,
      readOnly: _readonly,
      expands: !inline,
      minLines: inline ? 1 : null,
      maxLines: null,
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      inputFormatters: const [ListContinuationFormatter()],
      style: style,
      strutStyle: LiveMarkdownMetrics.strut(settings.fontSize),
      decoration: InputDecoration(
        hintText: l.content,
        filled: false,
        isDense: inline,
        contentPadding: EdgeInsets.symmetric(vertical: inline ? 0 : 8),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
      ),
    );

    return Actions(
      actions: {
        UndoTextIntent: CallbackAction<UndoTextIntent>(
          onInvoke: (_) {
            if (!_readonly) _history.undo();
            return null;
          },
        ),
        RedoTextIntent: CallbackAction<RedoTextIntent>(
          onInvoke: (_) {
            if (!_readonly) _history.redo();
            return null;
          },
        ),
      },
      child: inline
          ? Semantics(container: true, child: field(null))
          : Padding(
              padding: EdgeInsets.symmetric(horizontal: isDesktopApp ? 12 : 16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: OwnShape.editorMeasure,
                  ),
                  child: Semantics(
                    container: true,
                    child: PanelScrollbar(builder: field),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _saveStatus(AppLocalizations l) {
    final color = _failed ? context.own.error : context.own.textSecondary;
    final label = _failed
        ? l.saveFailedTitle
        : _dirty
        ? l.saving
        : l.saved;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _failed
                ? Icons.error_outline
                : _dirty
                ? Icons.edit_outlined
                : Icons.check_circle_outline,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditor(
    BuildContext context,
    BoxConstraints pane,
    AppSettings settings,
  ) {
    final l = AppLocalizations.of(context)!;
    // The notebook scaffold already removed the keyboard inset from its body.
    final keyboardOpen = View.of(context).viewInsets.bottom > 0;
    final localMedia = MediaQuery.of(context);
    final writingHeight =
        pane.maxHeight -
        localMedia.viewInsets.bottom -
        localMedia.padding.vertical;
    final hideToolbar =
        !isDesktopApp &&
        keyboardOpen &&
        _writing &&
        !_finding &&
        !_readonly &&
        writingHeight < 3 * kMinInteractiveDimension;
    final narrow = localMedia.size.width < 600;
    final showEditButton = !_writing && !_readonly && narrow && !isDesktopApp;
    final statusInDock = isDesktopApp && _writing && !_readonly;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Back closes the innermost layer first.
        if (_suggest.isOpen) {
          _suggest.dismiss();
        } else if (_finding) {
          _toggleFind();
        } else {
          _leave();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          _primary(LogicalKeyboardKey.keyB): () =>
              _runCommand(EditorCommand.bold),
          _primary(LogicalKeyboardKey.keyI): () =>
              _runCommand(EditorCommand.italic),
          _primary(LogicalKeyboardKey.keyK): () =>
              _runCommand(EditorCommand.link),
          _primary(LogicalKeyboardKey.keyS): isDesktopApp
              ? _saveAndSync
              : _save,
          if (isDesktopApp) _primary(LogicalKeyboardKey.keyW): _leave,
          if (isDesktopApp && widget.onSettings != null)
            _primary(LogicalKeyboardKey.comma): widget.onSettings!,
          _primary(LogicalKeyboardKey.keyF): _toggleFind,
          _primary(LogicalKeyboardKey.keyP, shift: true): () =>
              _setPreview(!_preview),
          if (!_readonly && _writing)
            const SingleActivator(LogicalKeyboardKey.keyY, control: true):
                _history.redo,
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_finding) {
              _toggleFind();
            } else if (_inline.range != null) {
              _setPreview(true);
            }
          },
        },
        child: Scaffold(
          backgroundColor: context.own.document,
          appBar: hideToolbar
              ? null
              : _finding
              ? NoteFindBar(
                  source: _text,
                  query: _find,
                  sourceFocus: _textFocus,
                  onClose: _toggleFind,
                  toolbarHeight:
                      Theme.of(context).appBarTheme.toolbarHeight ??
                      kToolbarHeight,
                  inline:
                      isDesktopApp &&
                      pane.maxWidth >=
                          440 *
                              (MediaQuery.textScalerOf(context).scale(16) / 16),
                  leading: (ModalRoute.of(context)?.canPop ?? false)
                      ? BackButton(onPressed: _leave)
                      : null,
                )
              : AppBar(
                  automaticallyImplyLeading: false,
                  // A pane next to the list has nothing to go back to.
                  leading: (ModalRoute.of(context)?.canPop ?? false)
                      ? BackButton(onPressed: _leave)
                      : null,
                  title: _appBarTitle(l, keyboardOpen: keyboardOpen),
                  actions: _actions(l),
                ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Header and routine status give way to the text when the
                // keyboard is up or the window is short. The widgets stay in
                // the tree (keyed), so focus, selection and composition
                // survive the change.
                final lowSpace = keyboardOpen || constraints.maxHeight < 360;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('banners'),
                      child: _banners(l),
                    ),
                    if (!isDesktopApp)
                      KeyedSubtree(
                        key: const ValueKey('header'),
                        child: ListenableBuilder(
                          listenable: _title,
                          builder: (context, _) => DocumentHeader(
                            title: _title.text.trim(),
                            favorite: _favorite,
                            collapsed: lowSpace && _writing,
                            onTitle: () => _openDetails(_Details.title),
                          ),
                        ),
                      ),
                    Expanded(
                      key: const ValueKey('body'),
                      child: Stack(
                        key: _bodyKey,
                        fit: StackFit.expand,
                        children: [
                          Positioned.fill(
                            child: _preview
                                ? MarkdownPreview(
                                    text: _text.text,
                                    readonly: _readonly,
                                    onEditAt: _startEditing,
                                    fontSize: settings.fontSize,
                                    monospace: settings.monospace,
                                    editingRange: _inline.range,
                                    inlineField: _inline.range == null
                                        ? null
                                        : _sourceField(
                                            l,
                                            settings,
                                            inline: true,
                                          ),
                                    onReplaceRange: _replaceRange,
                                    loadAttachment:
                                        (_row.remoteId ??
                                                widget.note.remoteId) ==
                                            null
                                        ? null
                                        : (path) async => (await ref.read(
                                            attachmentServiceProvider.future,
                                          )).load(_row, path),
                                  )
                                : _sourceField(l, settings),
                          ),
                          _popup(),
                        ],
                      ),
                    ),
                    if (statusInDock ||
                        keyboardOpen && !_failed && !showEditButton)
                      const SizedBox.shrink(key: ValueKey('status'))
                    else
                      Padding(
                        key: const ValueKey('status'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(child: _saveStatus(l)),
                            if (showEditButton) ...[
                              const SizedBox(width: OwnSpace.l),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: OwnSpace.s,
                                ),
                                child: FloatingActionButton(
                                  tooltip: l.editNote,
                                  onPressed: () => _startEditing(
                                    _text.selection.isValid
                                        ? _text.selection.extentOffset
                                        : 0,
                                  ),
                                  child: const Icon(Icons.edit),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_writing && !_readonly)
                      KeyedSubtree(
                        key: const ValueKey('dock'),
                        child: FormattingDock(
                          history: _history,
                          onPreview: hideToolbar
                              ? () => _setPreview(true)
                              : null,
                          onCommand: _runCommand,
                          onAttach: widget.onAttach == null ? null : _attach,
                          status: statusInDock ? _saveStatus(l) : null,
                        ),
                      )
                    else
                      const SizedBox.shrink(key: ValueKey('dock')),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
