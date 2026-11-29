part of 'notebook_test.dart';

void _panelTests(Future<_Env> Function(WidgetTester, List<_Seed>) open) {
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
    expect(find.widgetWithText(TextField, 'first text'), findsOneWidget);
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
