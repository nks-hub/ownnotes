part of 'notebook_test.dart';

void _panelTests(Future<_Env> Function(WidgetTester, List<_Seed>) open) {
  appTest('sync and server locks keep the notebook in place', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    final env = await open(tester, [
      const _Seed('Working note', content: 'First paragraph', remoteId: 7),
      const _Seed('Another note'),
    ]);
    await tester.tap(find.text('Working note'));
    await settle(tester);
    Finder rowText(String title) =>
        find.descendant(of: find.byType(NoteTile), matching: find.text(title));
    List<Rect> positions() => [
      tester.getRect(find.byTooltip('Search notes')),
      tester.getRect(rowText('Working note')),
      tester.getRect(rowText('First paragraph')),
      tester.getRect(rowText('Another note')),
      tester.getRect(find.byType(EditorScreen)),
      tester.getRect(find.byType(AccountSubtitle)),
    ];
    final initial = positions();
    for (final (state, problem) in [
      ('draft', null),
      ('sending', null),
      ('draft', 'locked'),
      ('sending', 'locked'),
      ('draft', 'locked_repeated'),
      ('clean', null),
    ]) {
      await tester.runAsync(() async {
        await (env.db.update(
          env.db.localNotes,
        )..where((n) => n.id.equals('n1'))).write(
          LocalNotesCompanion(
            syncState: Value(state),
            uploadProblem: Value(problem),
            baseTitle: const Value('Working note'),
            baseContent: const Value('First paragraph'),
            baseCategory: const Value(''),
            baseFavorite: const Value(false),
          ),
        );
        await env.db.recordSyncResult(
          env.accountId,
          completed: true,
          problem: problem,
        );
      });
      await settle(tester);
      expect(positions(), initial, reason: '$state $problem');
      if (problem != null) {
        expect(
          find.byTooltip('Saved on device · Locked on server'),
          findsOneWidget,
        );
      }
      if (problem == 'locked_repeated') {
        await tester.tap(find.byType(AccountSubtitle));
        await settle(tester);
        expect(
          find.textContaining('still has the original note locked'),
          findsOneWidget,
        );
        expect(find.text('Save as new note'), findsOneWidget);
        expect(find.text('Sync now'), findsOneWidget);
        Navigator.of(tester.element(find.text('Save as new note'))).pop();
        await settle(tester);
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  appTest('landscape keyboard leaves the current paragraph and caret visible', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.625;
    tester.view.physicalSize = const Size(2220, 1080);
    tester.view.padding = const FakeViewPadding(top: 63);
    await open(tester, [
      const _Seed(
        'Project',
        content: '# Report\n\nWrite here today\n\nKeep this',
      ),
    ]);
    await tester.tap(find.text('Project'));
    await settle(tester);
    await tester.tap(_renderedBody('Write here today'));
    await settle(tester);
    final widget = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Write here today'),
    );
    final controller = widget.controller!;
    final field = find.byWidgetPredicate(
      (w) => w is TextField && identical(w.controller, controller),
    );
    final selection = controller.selection;
    final focus = widget.focusNode!;
    expect(
      tester.getSemantics(field).rect.height,
      closeTo(tester.getSize(field).height, 1),
    );
    final preview = find.descendant(
      of: find.byType(EditorScreen),
      matching: find.byType(ListView),
    );
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    final editable = tester.state<EditableTextState>(input).renderEditable;
    void expectCaretVisible() {
      final visible = tester.getRect(preview);
      final caret = editable
          .getLocalRectForCaret(controller.selection.extent)
          .shift(editable.localToGlobal(Offset.zero));
      expect(visible.height, greaterThanOrEqualTo(48));
      expect(caret.top, greaterThanOrEqualTo(visible.top - 1));
      expect(caret.bottom, lessThanOrEqualTo(visible.bottom + 1));
    }

    // The Samsung keyboard left 501 physical pixels and Gboard left 394.
    for (final inset in [579.0, 686.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await settle(tester);
      await tester.pumpAndSettle();
      expectCaretVisible();
      expect(find.byTooltip('Format').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Preview').hitTestable(), findsOneWidget);
    }
    expect(focus.hasFocus, isTrue);
    expect(widget.controller!.selection, selection);
    final updated = widget.controller!.value.replaced(selection, 'X');
    tester.testTextInput.updateEditingValue(updated);
    await settle(tester);
    expect(tester.widget<TextField>(field).focusNode, same(focus));
    expectCaretVisible();
    tester.view.resetViewInsets();
    await settle(tester);
    expect(widget.controller!.value, updated);
    expect(focus.hasFocus, isTrue);
    expect(find.byTooltip('Edit source').hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  appTest('categories can be hidden and restored without losing the note', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });
    tester.view.physicalSize = const Size(1440, 820);
    final env = await open(tester, [
      const _Seed('Project', content: 'Saved text'),
    ]);
    await tester.tap(find.text('Project'));
    await settle(tester);
    final editor = find.byType(EditorScreen);
    final initial = tester.getRect(editor);
    await tester.tap(find.byTooltip('Hide categories'));
    await settle(tester);
    expect(find.byType(CategoryPanel), findsNothing);
    expect(tester.getRect(editor).width, greaterThan(initial.width));
    expect(find.text('Saved text'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(env.runtime)],
        child: const OwnNotesApp(),
      ),
    );
    await settle(tester);
    expect(find.byTooltip('Show categories'), findsOneWidget);
    tester.view.physicalSize = const Size(369, 905);
    await settle(tester);
    await tester.tap(find.byTooltip('Categories'));
    await settle(tester);
    await tester.tap(find.byTooltip('Hide categories'));
    await settle(tester);
    expect(find.byType(CategoryPanel), findsNothing);
    tester.view.physicalSize = const Size(1440, 820);
    await settle(tester);
    await tester.tap(find.byTooltip('Show categories'));
    await settle(tester);
    expect(find.byType(CategoryPanel), findsOneWidget);
    expect(
      tester.getRect(find.byType(EditorPane)).left,
      closeTo(initial.left, 1),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  appTest('an open foldable splits list and editor at the fold', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(
      () => SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty(),
    );
    // Inner display of a book-style foldable: narrower than 840 dp.
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.displayFeatures = const [
      DisplayFeature(
        bounds: Rect.fromLTWH(350, 0, 0, 800),
        type: DisplayFeatureType.fold,
        state: DisplayFeatureState.postureFlat,
      ),
    ];
    addTearDown(tester.view.reset);
    await open(tester, [const _Seed('Alpha', content: 'first text')]);
    expect(find.text('Select a note'), findsOneWidget);
    await tester.tap(find.text('Alpha'));
    await settle(tester);
    expect(find.text('Alpha'), findsWidgets);
    final editor = tester.getTopLeft(find.byType(EditorScreen));
    expect(editor.dx, 362);

    final divider = find.byKey(const ValueKey('resize-note-list'));
    await tester.drag(divider, const Offset(-48, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(EditorScreen)).dx, closeTo(314, 1));

    tester.view.displayFeatures = const [
      DisplayFeature(
        bounds: Rect.fromLTWH(342, 0, 16, 800),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureHalfOpened,
      ),
    ];
    await tester.pump();
    expect(divider, findsNothing);
    expect(tester.getRect(find.byType(NoteListView)).right, 342);
    expect(tester.getTopLeft(find.byType(EditorScreen)).dx, 358);
    await tester.tap(find.byTooltip('Categories'));
    await settle(tester);
    final drawerDivider = find.byKey(
      const ValueKey('resize-drawer-categories'),
    );
    await tester.drag(drawerDivider, const Offset(100, 0));
    await tester.pump();
    expect(tester.getRect(drawerDivider).right, closeTo(342, 1));
    await tester.tapAt(const Offset(590, 480));
    await settle(tester);

    // Folded: the cover display has no fold and shows one pane.
    tester.view.displayFeatures = const [];
    tester.view.physicalSize = const Size(380, 800);
    await settle(tester);
    expect(divider, findsNothing);
    expect(_renderedBody('first text'), findsOneWidget);
    expect(find.text('Select a note'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  appTest('splitters support mouse, keyboard, accessibility and a new window', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(
      () => SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty(),
    );
    tester.view.physicalSize = const Size(1440, 800);
    final env = await open(tester, [const _Seed('Alpha', content: 'body')]);
    final navigation = find.byType(CategoryPanel);
    final list = find.byType(NoteListView);
    final categories = find.byKey(const ValueKey('resize-categories'));
    final notes = find.byKey(const ValueKey('resize-note-list'));
    final initialNav = tester.getSize(navigation).width;
    final initialList = tester.getSize(list).width;
    await tester.drag(
      categories,
      const Offset(60, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(tester.getSize(navigation).width, closeTo(initialNav + 60, 1));
    await tester.drag(
      notes,
      const Offset(84, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    tester.semantics.performAction(
      find.semantics.byLabel('Resize note list'),
      SemanticsAction.decrease,
    );
    await tester.pump();
    final chosenList = initialList + 84;
    expect(tester.getSize(list).width, closeTo(chosenList, 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(env.runtime)],
        child: const OwnNotesApp(),
      ),
    );
    await settle(tester);
    expect(tester.getSize(navigation).width, closeTo(initialNav + 60, 1));
    expect(tester.getSize(list).width, closeTo(chosenList, 1));
    tester.view.physicalSize = const Size(620, 800);
    await settle(tester);
    expect(categories, findsNothing);
    await tester.drag(notes, const Offset(400, 0));
    await tester.pump();
    expect(
      tester.getSize(find.byType(EditorPane)).width,
      greaterThanOrEqualTo(256),
    );
    tester.view.physicalSize = const Size(1440, 800);
    tester.view.displayFeatures = const [
      DisplayFeature(
        bounds: Rect.fromLTWH(670, 0, 20, 800),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureHalfOpened,
      ),
    ];
    await tester.pump();
    expect(notes, findsNothing);
    expect(tester.getRect(list).right, 670);
    final widthAtHinge = tester.getSize(list).width;
    await tester.drag(
      categories,
      const Offset(-40, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(tester.getSize(list).width, closeTo(widthAtHinge + 40, 1));
    expect(tester.getRect(list).right, 670);
    expect(tester.getTopLeft(find.byType(EditorPane)).dx, 690);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  appTest('dragging a scrollbar moves only its own long notebook panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1360, 760);
    await open(tester, [
      for (var i = 0; i < 90; i++) _Seed('Note $i', category: 'Category $i'),
    ]);
    Scrollbar bar(Finder parent) => tester.widget<Scrollbar>(
      find.descendant(of: parent, matching: find.byType(Scrollbar)),
    );
    final categories = find.byType(CategoryPanel);
    final list = find.byType(NoteListView);
    final left = bar(categories).controller!;
    final middle = bar(list).controller!;
    for (final panel in [categories, list]) {
      final area = tester.getRect(panel);
      await tester.dragFrom(
        Offset(area.right - 4, area.top + 12),
        const Offset(0, 165),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(left.offset, greaterThan(0));
      if (panel == categories) expect(middle.offset, 0);
    }
    expect(middle.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
