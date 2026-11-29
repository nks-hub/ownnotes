part of '../home.dart';

extension _NotebookView on _HomeScreenState {
  Widget _noAccount(AppLocalizations l) => Scaffold(
    appBar: AppBar(
      title: Text(l.appTitle),
      actions: [
        if (isDesktopApp) const DesktopUpdatesButton(),
        IconButton(
          tooltip: l.addAccount,
          onPressed: _addAccount,
          icon: const Icon(Icons.person_add_outlined),
        ),
      ],
    ),
    body: OwnStateView(
      icon: Icons.cloud_outlined,
      title: l.noAccounts,
      actions: [
        OwnButton.primary(
          label: l.connectNextcloud,
          icon: Icons.login,
          onPressed: _addAccount,
        ),
        if (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS))
          OwnButton.secondary(
            label: l.scanLoginQr,
            icon: Icons.qr_code_scanner,
            onPressed: () => _addAccount(startWithQr: true),
          ),
      ],
    ),
  );

  Widget _screen(
    Account account,
    List<Account> accounts,
    bool locked,
    AppLocalizations l,
  ) {
    final notesAsync = ref.watch(notesProvider(account.id));
    final notes = notesAsync.valueOrNull;
    final status = ref.watch(syncStatusProvider(account.id)).valueOrNull;
    final attention =
        ref.watch(attentionProvider(account.id)).valueOrNull ?? const [];
    final index = notes == null
        ? null
        : _indexFor(account.id, notes, locked, l);
    final media = MediaQuery.of(context);
    final fold = verticalFold(media);
    final tabletop = fold == null ? tabletopFold(media) : null;
    final textScale = media.textScaler.scale(16) / 16;
    _layout = notebookLayout(
      media.size.width,
      textScale,
      fold: fold != null || tabletop != null,
    );
    final fixedHinge = fold != null && hasFixedBookHinge(media, fold);
    if (_layout == NotebookLayout.threePane &&
        (tabletop != null || (fixedHinge && fold.left < 440 * textScale))) {
      _layout = NotebookLayout.twoPane;
    }
    var scope = _scope;
    if (index != null &&
        scope == NoteScope.category &&
        _viewId == null &&
        !index.paths.contains(_category)) {
      scope = NoteScope.all;
    }
    final rows = index == null
        ? const <NoteRow>[]
        : _visibleRows(index, scope, l);
    final selecting = _selected.isNotEmpty;
    final dockable = _layout == NotebookLayout.threePane;
    final inlineNav = dockable && _widths.showCategories;
    final editorOnly = _layout == NotebookLayout.phone && _pane.isOpen;
    final keyboardSpace =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    // Two stacked app bars otherwise leave no space to type above a phone IME.
    final compactKeyboard =
        !isDesktopApp &&
        _layout == NotebookLayout.twoPane &&
        _pane.isOpen &&
        tabletop == null &&
        media.viewInsets.bottom > 0 &&
        keyboardSpace < 5 * kMinInteractiveDimension;

    final panel = index == null
        ? null
        : CategoryPanel(
            tree: index.tree,
            total: index.rows.length,
            favorites: index.favorites,
            uncategorised: index.uncategorised,
            shared: index.shared,
            attention: attention.length,
            scope: scope,
            category: _category,
            expanded: _expanded,
            savedViews: _views,
            activeViewId: _viewId,
            subtree: _subtree,
            onSubtree: _setSubtree,
            onSelect: (s, c) => _go(s, category: c),
            onToggle: _toggleExpanded,
            onSelectView: (v) => _go(
              v.scope,
              category: v.category,
              viewId: v.id,
              filters: v.filters,
              query: v.query,
            ),
            onDeleteView: _deleteView,
            onCloseDrawer: dockable
                ? null
                : () => _scaffold.currentState?.closeDrawer(),
            onSettings: () {
              _scaffold.currentState?.closeDrawer();
              _openSettings(account);
            },
          );

    final widths = _layout == NotebookLayout.phone || tabletop != null
        ? null
        : NotebookWidths(
            width: media.size.width,
            desktop: isDesktopApp,
            navigation: inlineNav && panel != null,
            textScale: textScale,
            savedNavigation: _widths.navigation,
            savedList: _widths.list,
            fold: fold,
            fixedHinge: fixedHinge,
          );

    final content = _content(
      account,
      index,
      notesAsync,
      rows,
      scope,
      attention,
      status,
      l,
    );
    final list = Column(
      children: [
        if (status != null && !(_searching && media.viewInsets.bottom > 0))
          NotebookStatusArea(
            status: status,
            reauthRequired: account.state == 'reauthRequired',
            saveFailures: attention
                .where((a) => a.kind == AttentionKind.saveFailure)
                .length,
            syncing: _busy,
            showChecking: _checking,
            downloaded: index?.rows.length ?? 0,
            attentionShown: scope == NoteScope.attention,
            onSyncNow: () => _sync(account.id),
            onSignIn: () => _reauthenticate(account),
            onOpenAttention: () => _go(NoteScope.attention),
          ),
        if (!selecting) _searchHeader(l),
        if (_searching && !selecting)
          FilterRow(
            filters: _filters,
            onChanged: _setFilters,
            scopeLabel: scope == NoteScope.all || _viewId != null
                ? null
                : _scopeTitle(scope, l),
            onClearScope: () => _go(
              NoteScope.all,
              filters: _filters,
              query: _searchField.text,
              keepSearch: true,
            ),
          ),
        if (selecting) _bulkNotice(l),
        Expanded(child: content),
      ],
    );

    final Widget body;
    if (_layout == NotebookLayout.phone) {
      body = _pane.isOpen
          ? EditorPane(controller: _pane)
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: list,
              ),
            );
    } else if (tabletop != null) {
      body = FoldSplit(
        fold: tabletop,
        top: EditorPane(controller: _pane),
        bottom: list,
      );
    } else {
      final panes = widths!;
      body = Row(
        children: [
          if (inlineNav && panel != null) ...[
            SizedBox(
              key: const ValueKey('categories-pane'),
              width: panes.categories.value,
              child: panel,
            ),
            NotebookDivider(
              key: const ValueKey('resize-categories'),
              label: l.resizeCategories,
              range: panes.categories,
              width: panes.divider,
              onChanged: (width) => _widths.resize(true, width),
              onFinished: () => _widths.save(true),
            ),
          ],
          SizedBox(
            key: const ValueKey('notes-pane'),
            width: panes.list.value,
            child: list,
          ),
          if (fixedHinge)
            SizedBox(width: panes.editorStart - panes.listEnd)
          else
            NotebookDivider(
              key: const ValueKey('resize-note-list'),
              label: l.resizeNoteList,
              range: panes.list,
              width: panes.divider,
              onChanged: (width) => _widths.resize(false, width),
              onFinished: () => _widths.save(false),
            ),
          Expanded(
            key: const ValueKey('document-pane'),
            child: EditorPane(controller: _pane),
          ),
        ],
      );
    }
    final listEnd = widths?.listEnd;
    final drawerDivider = NotebookWidths.dividerWidth(isDesktopApp);
    final drawerWidth = NotebookWidths.drawer(
      (fixedHinge ? fold.left : media.size.width - 48) - drawerDivider,
      textScale,
      _widths.navigation,
    );

    final primary =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator key(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, control: !primary, meta: primary, shift: shift);
    return PopScope(
      canPop: !_searching && !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _pane.isOpen) return;
        _escape();
      },
      child: CallbackShortcuts(
        bindings: {
          key(LogicalKeyboardKey.keyN): () =>
              _createKind(account.id, NewKind.note),
          key(LogicalKeyboardKey.keyN, shift: true): () =>
              _createKind(account.id, NewKind.checklist),
          key(LogicalKeyboardKey.keyF): _openSearch,
          key(LogicalKeyboardKey.keyF, shift: true): _openSearch,
          if (isDesktopApp) ...{
            key(LogicalKeyboardKey.keyS): () =>
                _saveAndSyncNotebook(account.id),
            if (_pane.isOpen) key(LogicalKeyboardKey.keyW): _pane.close,
            key(LogicalKeyboardKey.comma): () => _openSettings(account),
          },
          const SingleActivator(LogicalKeyboardKey.escape): _escape,
        },
        child: Focus(
          focusNode: _homeFocus,
          autofocus: true,
          child: Scaffold(
            key: _scaffold,
            drawer: dockable || panel == null || editorOnly
                ? null
                : _layout == NotebookLayout.phone
                ? Drawer(child: panel)
                : Drawer(
                    width: drawerWidth.value + drawerDivider,
                    child: Row(
                      children: [
                        Expanded(child: panel),
                        NotebookDivider(
                          key: const ValueKey('resize-drawer-categories'),
                          label: l.resizeCategories,
                          range: drawerWidth,
                          width: drawerDivider,
                          onChanged: (width) => _widths.resize(true, width),
                          onFinished: () => _widths.save(true),
                        ),
                      ],
                    ),
                  ),
            appBar: editorOnly || compactKeyboard
                ? null
                : _appBar(
                    account,
                    accounts,
                    status,
                    attention,
                    scope,
                    l,
                    inlineNav,
                  ),
            floatingActionButtonLocation: listEnd == null
                ? null
                : PaneEndFloat(listEnd),
            // Typing on a half-open foldable: the keyboard covers the list.
            floatingActionButton:
                selecting ||
                    editorOnly ||
                    (tabletop != null && media.viewInsets.bottom > 0)
                ? null
                : FloatingActionButton(
                    tooltip: l.newNote,
                    onPressed: () => _newMenu(account.id),
                    child: const Icon(Icons.add),
                  ),
            body: SafeArea(
              top: compactKeyboard,
              left: false,
              right: false,
              bottom: false,
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    Account account,
    NoteIndex? index,
    AsyncValue<List<LocalNote>> notesAsync,
    List<NoteRow> rows,
    NoteScope scope,
    List<AttentionItem> attention,
    AccountSyncStatus? status,
    AppLocalizations l,
  ) {
    if (index == null) {
      if (notesAsync.hasError) {
        return OwnStateView.error(
          title: l.loadFailed,
          actions: [
            OwnButton.primary(
              label: l.retry,
              icon: Icons.refresh,
              onPressed: () => ref.invalidate(notesProvider(account.id)),
            ),
          ],
        );
      }
      return _ListSkeleton(label: l.checkingForUpdates);
    }
    if (scope == NoteScope.attention) {
      final query = _query.toLowerCase();
      final filtering = query.isNotEmpty || !_filters.isEmpty;
      final items = filtering
          ? attention.where((item) {
              final note = item.note;
              if (note == null) {
                return _filters.isEmpty &&
                    l.untitled.toLowerCase().contains(query);
              }
              final row = NoteRow.of(note);
              return row.haystack.contains(query) && _filters.matches(row);
            }).toList()
          : attention;
      if (filtering && items.isEmpty) return _emptySearch(l);
      return AttentionList(
        items: items,
        actions: _attentionActions(account.id),
        controller: _scroll,
      );
    }
    if (rows.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _sync(account.id),
        child: LayoutBuilder(
          builder: (context, box) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              SizedBox(
                height: box.maxHeight,
                child: _emptyState(index, account.id, scope, status, l),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _sync(account.id),
      child: NoteListView(
        pinned: _pins[account.id] ?? const {},
        rows: rows,
        showCategory: scope == NoteScope.all || _viewId != null,
        selected: _selected,
        openId: _pane.openId,
        controller: _scroll,
        actions: NoteListActions(
          onOpen: (r) => _edit(r.note),
          onToggleSelect: _toggleSelect,
          onMenu: _rowMenu,
          onContextMenu: isDesktopApp
              ? (row, position) => _rowMenu(row, position: position)
              : null,
          onFavorite: (r) => _favorite([r]),
          onMoreSwipe: (r) =>
              _rowMenu(r, only: {RowAction.move, RowAction.delete}),
          onRetry: (_) => _sync(account.id),
        ),
      ),
    );
  }

  Widget _emptyState(
    NoteIndex index,
    String accountId,
    NoteScope scope,
    AccountSyncStatus? status,
    AppLocalizations l,
  ) {
    Widget create(
      String label, {
      String category = '',
      bool favorite = false,
    }) => OwnButton.primary(
      label: label,
      icon: Icons.add,
      onPressed: () =>
          _create(accountId, category: category, favorite: favorite),
    );
    if (index.rows.isEmpty) {
      if (_busy && status?.lastCheckedAt == null) {
        return OwnStateView(
          icon: Icons.cloud_download_outlined,
          title: l.downloadingTitle,
        );
      }
      return OwnStateView(
        icon: Icons.note_add_outlined,
        title: l.noNotes,
        actions: [create(l.createNoteAction)],
      );
    }
    if (_query.isNotEmpty || !_filters.isEmpty) {
      return _emptySearch(l);
    }
    return switch (scope) {
      NoteScope.favorites => OwnStateView(
        icon: Icons.star_outline,
        title: l.emptyFavoritesTitle,
        message: l.emptyFavoritesBody,
      ),
      NoteScope.shared => OwnStateView(
        icon: Icons.group_outlined,
        title: l.emptySharedTitle,
        message: l.emptySharedBody,
      ),
      NoteScope.category => OwnStateView(
        icon: Icons.folder_outlined,
        title: l.emptyCategoryTitle(_category),
        actions: [create(l.createHere, category: _category)],
      ),
      _ => OwnStateView(
        icon: Icons.folder_outlined,
        title: l.noNotesHere,
        actions: [create(l.newNoteHere)],
      ),
    };
  }

  Widget _emptySearch(AppLocalizations l) => OwnStateView(
    icon: Icons.search_off,
    title: l.noMatches,
    message: _query.isEmpty ? null : '“$_query”',
    actions: [
      if (!_filters.isEmpty)
        OwnButton.primary(
          label: l.clearFilters,
          onPressed: () => _setFilters(NoteFilters.none),
        ),
      if (_query.isNotEmpty)
        OwnButton.secondary(label: l.clearSearch, onPressed: _clearQuery),
    ],
  );

  Widget _bulkNotice(AppLocalizations l) {
    final rows = _selectedRows;
    final notes = [
      if (!rows.every((r) => canFavorite(r.note))) l.bulkMixedFavorite,
      if (!rows.every(canMove)) l.bulkMixedMove,
      if (!rows.every((r) => canDelete(r.note))) l.bulkMixedDelete,
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    final colors = context.own;
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OwnSpace.phoneInset,
          vertical: OwnSpace.s,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 18, color: colors.info),
            const SizedBox(width: OwnSpace.s),
            Expanded(
              child: Text(
                notes.join(' '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _scopeTitle(NoteScope scope, AppLocalizations l) => switch (scope) {
    NoteScope.all => l.allNotes,
    NoteScope.favorites => l.favorites,
    NoteScope.uncategorised => l.uncategorised,
    NoteScope.shared => l.sharedWithMe,
    NoteScope.attention => l.needsAttention,
    NoteScope.category => _category,
  };

  AppBar _appBar(
    Account account,
    List<Account> accounts,
    AccountSyncStatus? status,
    List<AttentionItem> attention,
    NoteScope scope,
    AppLocalizations l,
    bool inlineNav,
  ) {
    if (_selected.isNotEmpty) return _selectionBar(l);
    final view = _views.where((v) => v.id == _viewId).firstOrNull;
    final title = view?.name ?? _scopeTitle(scope, l);
    final name = _accountLabel(account, accounts);
    final offline = status?.problem == 'offline' && status!.pendingUploads == 0;
    final media = MediaQuery.of(context);
    final inlineAccount =
        isDesktopApp &&
        media.size.width >= 720 &&
        media.textScaler.scale(16) < 16 * 1.3;
    final heading = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
    final subtitle = AccountSubtitle(
      name: name,
      busy: _busy,
      offline: offline,
      attention:
          status != null &&
          (status.needsAttention > 0 || account.state == 'reauthRequired'),
      onTap: () => showSyncDetails(
        context,
        accountId: account.id,
        onSyncNow: () => _sync(account.id),
        onOpenAttention: () => _go(NoteScope.attention),
      ),
    );
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: inlineAccount
          ? null
          : (media.textScaler.scale(38) * 1.45 + 8).clamp(
              64.0,
              double.infinity,
            ),
      titleSpacing: 0,
      leading: _layout == NotebookLayout.threePane
          ? IconButton(
              tooltip: inlineNav
                  ? l.hideCategoriesPanel
                  : l.showCategoriesPanel,
              icon: Icon(inlineNav ? Icons.menu_open : Icons.menu),
              onPressed: _widths.toggleCategories,
            )
          : IconButton(
              tooltip: l.categoriesMenu,
              onPressed: () => _scaffold.currentState?.openDrawer(),
              icon: const Icon(Icons.menu),
            ),
      title: inlineAccount
          ? Row(
              children: [
                Flexible(child: heading),
                const SizedBox(width: OwnSpace.m),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: subtitle,
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [heading, subtitle],
            ),
      actions: [
        _accountButton(account, l),
        PopupMenuButton<String>(
          tooltip: l.moreOptions,
          icon: const Icon(Icons.more_vert),
          onSelected: (value) => switch (value) {
            'sync' => _sync(account.id),
            'select' => _selectFirst(),
            'sort' => _sortSheet(),
            'settings' => _openSettings(account),
            _ => _importKeep(account.id),
          },
          itemBuilder: (_) => [
            _menuItem('sync', Icons.sync, l.syncNow),
            if (scope != NoteScope.attention)
              _menuItem('select', Icons.checklist_rtl, l.selectNotes),
            _menuItem('sort', Icons.tune, l.sortAndFilter),
            _menuItem('settings', Icons.settings_outlined, l.settings),
            _menuItem('import', Icons.upload_file_outlined, l.importKeep),
          ],
        ),
      ],
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) =>
      PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: OwnSpace.m),
            Expanded(child: Text(label)),
          ],
        ),
      );

  Widget _searchHeader(AppLocalizations l) {
    final colors = context.own;
    final desktop = isDesktopApp;
    final radius = BorderRadius.circular(desktop ? OwnShape.compactRadius : 14);
    final iconConstraints = desktop
        ? const BoxConstraints(minWidth: 36, minHeight: 36)
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwnSpace.m,
        OwnSpace.xs,
        OwnSpace.m,
        OwnSpace.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: _searching
                ? TextField(
                    controller: _searchField,
                    focusNode: _searchFocus,
                    textInputAction: TextInputAction.search,
                    style: Theme.of(context).textTheme.bodyMedium,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: colors.raised,
                      hintText: l.search,
                      hintMaxLines: 1,
                      prefixIconConstraints: iconConstraints,
                      suffixIconConstraints: iconConstraints,
                      prefixIcon: IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).backButtonTooltip,
                        onPressed: _closeSearch,
                        icon: const BackButtonIcon(),
                      ),
                      suffixIcon: _searchField.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l.clearSearch,
                              onPressed: _clearQuery,
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                      border: OutlineInputBorder(
                        borderRadius: radius,
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: radius,
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: _onSearch,
                  )
                : Tooltip(
                    message: l.search,
                    excludeFromSemantics: true,
                    child: Material(
                      color: colors.raised,
                      borderRadius: radius,
                      child: InkWell(
                        borderRadius: radius,
                        onTap: _openSearch,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: desktop ? 36 : OwnShape.target,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: OwnSpace.m,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.search_rounded,
                                  size: 21,
                                  color: colors.textSecondary,
                                ),
                                const SizedBox(width: OwnSpace.s),
                                Expanded(
                                  child: Text(
                                    l.search,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: colors.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          IconButton(
            tooltip: l.sortAndFilter,
            onPressed: _sortSheet,
            icon: Icon(
              Icons.tune_rounded,
              color: _filters.isEmpty ? colors.textSecondary : colors.accent,
            ),
          ),
        ],
      ),
    );
  }

  AppBar _selectionBar(AppLocalizations l) {
    final rows = _selectedRows;
    final allFavorite = rows.isNotEmpty && rows.every((r) => r.note.favorite);
    final favoriteOk = rows.every((r) => canFavorite(r.note));
    final moveOk = rows.every(canMove);
    final deleteOk = rows.every((r) => canDelete(r.note));
    return AppBar(
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: l.clearSelection,
        onPressed: _clearSelection,
        icon: const Icon(Icons.close),
      ),
      title: Text(l.selectedCount(rows.length)),
      actions: [
        IconButton(
          tooltip: allFavorite ? l.bulkUnfavorite : l.bulkFavorite,
          onPressed: favoriteOk ? () => _favorite(rows) : null,
          icon: Icon(allFavorite ? Icons.star : Icons.star_outline),
        ),
        IconButton(
          tooltip: l.bulkMove,
          onPressed: moveOk ? () => _move(rows) : null,
          icon: const Icon(Icons.drive_file_move_outlined),
        ),
        IconButton(
          tooltip: l.bulkExport,
          onPressed: () => _export(rows),
          icon: const Icon(Icons.ios_share),
        ),
        IconButton(
          tooltip: l.delete,
          onPressed: deleteOk ? () => _delete(rows, confirm: true) : null,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  void _openSettings(Account account) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/settings'),
      builder: (_) =>
          SettingsScreen(account: account, prepareUpdate: _pane.close),
    ),
  );

  String _accountLabel(Account account, List<Account> accounts) {
    final name =
        ref.watch(accountDisplayNameProvider(account)).valueOrNull ??
        account.loginName;
    final clash = accounts.any(
      (a) => a.id != account.id && a.loginName == account.loginName,
    );
    return clash ? '$name · ${Uri.parse(account.server).host}' : name;
  }

  Widget _accountButton(Account account, AppLocalizations l) {
    final name =
        ref.watch(accountDisplayNameProvider(account)).valueOrNull ??
        account.loginName;
    return IconButton(
      tooltip: l.switchAccount,
      onPressed: _busy
          ? null
          : () => showAccountSwitcher(
              context,
              currentId: account.id,
              beforeSwitch: _pane.close,
            ),
      icon: SizedBox.square(
        dimension: 32,
        child: AccountAvatar(account: account, name: name),
      ),
    );
  }

  void _addAccount({bool startWithQr = false}) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/login'),
          builder: (_) => LoginScreen(startWithQr: startWithQr),
        ),
      );

  void _reauthenticate(Account account) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/login'),
      builder: (_) => LoginScreen(reauthenticate: account),
    ),
  );
}

/// Placeholder rows while no cached content exists. Static, so reduced
/// motion has nothing to switch off.
class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.own;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(OwnShape.compactRadius),
      ),
    );
    return Semantics(
      label: label,
      liveRegion: true,
      child: ExcludeSemantics(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < 6; i++)
              Padding(
                padding: const EdgeInsets.all(OwnSpace.phoneInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(180, 16),
                    const SizedBox(height: OwnSpace.s),
                    bar(280, 12),
                    const SizedBox(height: OwnSpace.xs),
                    bar(120, 12),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
