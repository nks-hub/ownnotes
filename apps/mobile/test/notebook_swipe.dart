part of 'notebook_test.dart';

void _registerSwipeScrollTest() {
  testWidgets(
    'a sideways start still lets the note list scroll vertically',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 690);
      addTearDown(tester.view.reset);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final actions = <String>[];
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: NoteListView(
              rows: List.generate(
                55,
                (i) =>
                    NoteRow.of(_note(title: 'Row $i').copyWith(id: 'row-$i')),
              ),
              showCategory: false,
              selected: const {},
              openId: null,
              controller: controller,
              actions: NoteListActions(
                onOpen: (_) => actions.add('open'),
                onToggleSelect: (_) => actions.add('select'),
                onMenu: (_) => actions.add('menu'),
                onFavorite: (_) => actions.add('favorite'),
                onMoreSwipe: (_) => actions.add('more'),
                onRetry: (_) => actions.add('retry'),
              ),
            ),
          ),
        ),
      );
      final drag = await tester.startGesture(const Offset(180, 350));
      await drag.moveBy(const Offset(-26, -4));
      await drag.moveBy(const Offset(-16, -67));
      await drag.moveBy(const Offset(-15, -105));
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(90));
      expect(actions, isEmpty);

      await tester.flingFrom(
        const Offset(180, 350),
        const Offset(-54, 3),
        1700,
      );
      await tester.pumpAndSettle();
      expect(actions, isEmpty);
      await tester.dragFrom(const Offset(265, 350), const Offset(-175, -13));
      await tester.pumpAndSettle();
      expect(actions, ['favorite']);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
