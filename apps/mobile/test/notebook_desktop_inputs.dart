part of 'notebook_test.dart';

Finder _renderedBody(String text) => find.descendant(
  of: find.byType(EditorScreen),
  matching: find.text(text, findRichText: true),
);

void _desktopInputTests(
  Future<_Env> Function(WidgetTester, List<_Seed>, {MockClient? transport})
  open,
) {
  final desktops = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  });

  Future<void> shortcut(WidgetTester tester, LogicalKeyboardKey key) async {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
  }

  appTest(
    'the new note button stays full size when the notebook rebuilds',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 840);
      await open(tester, [const _Seed('First')]);
      final button = find.byTooltip('New note');
      final bounds = tester.getRect(button);
      expect(bounds.width, greaterThanOrEqualTo(kMinInteractiveDimension));

      await tester.tap(find.byTooltip('Search notes'));
      await tester.pump();
      await tester.pump(kFloatingActionButtonSegue);
      expect(tester.getRect(button), bounds);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Daily note'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  appTest('desktop save shortcut flushes before sync from editor and list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 840);
    _Env? mounted;
    final savedDuringRequest = <String>[];
    final transport = MockClient((request) async {
      final env = mounted;
      if (env != null) {
        final note = await env.db.note(env.accountId, 'n1');
        savedDuringRequest.add(note!.content);
      }
      throw Exception('offline');
    });
    final env = await open(tester, [
      const _Seed('First', content: 'original', remoteId: 7),
    ], transport: transport);
    await tester.tap(find.text('First'));
    await settle(tester);
    mounted = env;
    await tester.tap(_renderedBody('original'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'original'),
      'saved in editor',
    );
    await shortcut(tester, LogicalKeyboardKey.keyS);
    await settle(tester);
    expect(savedDuringRequest, isNotEmpty);
    expect(savedDuringRequest.toSet(), {'saved in editor'});

    await tester.enterText(
      find.widgetWithText(TextField, 'saved in editor'),
      'saved from the list',
    );
    await tester.tap(find.byTooltip('Search notes'));
    await tester.pump();
    savedDuringRequest.clear();
    await shortcut(tester, LogicalKeyboardKey.keyS);
    await settle(tester);
    expect(savedDuringRequest, isNotEmpty);
    expect(savedDuringRequest.toSet(), {'saved from the list'});
  }, variant: desktops);

  appTest('desktop close shortcut saves the note from list or editor focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 840);
    final env = await open(tester, [const _Seed('First', content: 'body')]);
    await tester.tap(find.text('First'));
    await settle(tester);
    await tester.tap(_renderedBody('body'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'body'), 'written');
    await tester.tap(find.byTooltip('Search notes'));
    await tester.pump();
    await shortcut(tester, LogicalKeyboardKey.keyW);
    await settle(tester);
    expect(find.byType(EditorScreen), findsNothing);
    expect(find.text('Select a note'), findsOneWidget);
    expect(
      (await tester.runAsync(() => env.db.note(env.accountId, 'n1')))!.content,
      'written',
    );

    tester.view.physicalSize = const Size(500, 800);
    await settle(tester);
    await tester.tap(find.text('First'));
    await settle(tester);
    await tester.tap(_renderedBody('written'));
    await tester.pump();
    await shortcut(tester, LogicalKeyboardKey.keyW);
    await settle(tester);
    expect(find.byType(EditorScreen), findsNothing);
    expect(find.text('First'), findsOneWidget);
  }, variant: desktops);

  appTest(
    'desktop settings shortcut works with the list and with a narrow editor focused',
    (tester) async {
      await open(tester, [const _Seed('First', content: 'body')]);
      await tester.tap(find.byTooltip('Search notes'));
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.comma);
      await settle(tester);
      expect(find.text('Appearance'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      await tester.tap(find.text('First'));
      await settle(tester);
      await tester.tap(_renderedBody('body'));
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.comma);
      await settle(tester);
      expect(find.text('Appearance'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(find.widgetWithText(TextField, 'body'), findsOneWidget);
    },
    variant: desktops,
  );

  appTest(
    'desktop mouse menu pins independently of favorites, moves, shares and confirms deletion',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 840);
      final env = await open(tester, [
        const _Seed('First', favorite: true, category: 'Work'),
        const _Seed('Second', content: 'body'),
        const _Seed('Locked', readonly: true),
      ]);
      Finder tile(String id) => find.byKey(ValueKey('tile-$id'));
      Future<Offset> menu(String id) async {
        final at = tester.getTopLeft(tile(id)) + const Offset(90, 16);
        await tester.tapAt(
          at,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        return at;
      }

      final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await hover.addPointer(location: const Offset(1080, 800));
      await hover.moveTo(tester.getCenter(tile('n2')));
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
      await hover.removePointer();

      final at = await menu('n2');
      final first = find.widgetWithText(PopupMenuItem<RowAction>, 'Open');
      expect(tester.getRect(first).left, closeTo(at.dx, 2));
      expect(tester.getRect(first).top, closeTo(at.dy, 10));
      for (final label in ['Pin to top', 'Move', 'Share', 'Delete']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('Pin to top'));
      await settle(tester);
      expect(
        tester.getTopLeft(tile('n2')).dy,
        lessThan(tester.getTopLeft(tile('n1')).dy),
      );
      expect(
        (await tester.runAsync(
          () => env.db.note(env.accountId, 'n2'),
        ))!.favorite,
        isFalse,
      );
      final sent = <(String, String, bool)>[];
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            runtimeProvider.overrideWithValue(env.runtime),
            copySenderProvider.overrideWithValue(
              ({required title, required text, required asFile}) async =>
                  sent.add((title, text, asFile)),
            ),
          ],
          child: const OwnNotesApp(),
        ),
      );
      await settle(tester);
      expect(
        tester.getTopLeft(tile('n2')).dy,
        lessThan(tester.getTopLeft(tile('n1')).dy),
      );
      await menu('n2');
      await tester.tap(find.text('Unpin'));
      await settle(tester);
      expect(
        tester.getTopLeft(tile('n1')).dy,
        lessThan(tester.getTopLeft(tile('n2')).dy),
      );

      await menu('n2');
      await tester.tap(find.text('Move'));
      await settle(tester);
      await tester.tap(find.widgetWithText(MenuRow, 'Work'));
      await settle(tester);
      expect(
        (await tester.runAsync(
          () => env.db.note(env.accountId, 'n2'),
        ))!.category,
        'Work',
      );

      await menu('n2');
      await tester.tap(find.text('Share'));
      await settle(tester);
      expect(find.text('Send a copy'), findsOneWidget);
      expect(find.byType(EditorScreen), findsNothing);
      final sendText = find.text(
        defaultTargetPlatform == TargetPlatform.linux
            ? 'Copy text to clipboard'
            : 'Send as text',
      );
      await tester.tap(sendText);
      await tester.pump();
      expect(sent, [('Second', 'body', false)]);
      await tester.tapAt(const Offset(4, 4));
      await settle(tester);

      await tester.tap(find.text('Second'));
      await settle(tester);
      await tester.tap(_renderedBody('body'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'body'),
        'latest edit',
      );
      await menu('n2');
      await tester.tap(find.text('Share'));
      await settle(tester);
      await tester.tap(sendText);
      await tester.pump();
      expect(sent.last, ('Second', 'latest edit', false));
      await tester.tapAt(const Offset(4, 4));
      await settle(tester);
      expect(find.text('Send a copy'), findsNothing);

      await menu('n3');
      for (final label in ['Move', 'Delete']) {
        final action = tester.widget<PopupMenuItem<RowAction>>(
          find.widgetWithText(PopupMenuItem<RowAction>, label),
        );
        expect(action.enabled, isFalse);
      }
      await tester.tapAt(const Offset(1080, 820));
      await settle(tester);
      await menu('n2');
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Delete 1 note?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(tile('n2'), findsOneWidget);
      await menu('n2');
      await tester.tap(find.text('Delete'));
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await settle(tester);
      expect(tile('n2'), findsNothing);
      expect(find.text('Undo'), findsOneWidget);
    },
    variant: desktops,
  );
}
