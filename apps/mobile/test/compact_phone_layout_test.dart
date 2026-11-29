import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/design/design.dart';
import 'package:nextcloudnotes/features/editor/document_header.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';

void main() {
  testWidgets(
    'phone rows and title stay compact with separate touch targets',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(369, 905);
      addTearDown(tester.view.reset);
      var opened = 0;
      var menus = 0;
      const excerpt =
          'A long note preview with a second sentence that usually wraps.';
      const menuKey = ValueKey('row-menu');
      Future<void> show(double scale) async {
        final scaler = TextScaler.linear(scale);
        await tester.pumpWidget(
          MaterialApp(
            theme: OwnTheme.light(scaler),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: scaler),
              child: child!,
            ),
            home: Scaffold(
              appBar: AppBar(title: const Text('Notebook')),
              body: Column(
                children: [
                  DocumentHeader(
                    title: 'Project notes',
                    favorite: false,
                    collapsed: false,
                    onTitle: () => opened++,
                  ),
                  OwnNoteRowFrame(
                    title: 'Weekly review',
                    semanticLabel: 'Weekly review',
                    excerpt: excerpt,
                    meta: const ['Today'],
                    onTap: () => opened++,
                    trailing: IconButton(
                      key: menuKey,
                      tooltip: 'Note actions',
                      onPressed: () => menus++,
                      icon: const Icon(Icons.more_horiz),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(1);
      final row = find.byType(OwnNoteRowFrame);
      final header = find.byType(DocumentHeader);
      final menu = find.byKey(menuKey);
      final rowHeight = tester.getSize(row).height;
      expect(rowHeight, inInclusiveRange(48, 82));
      expect(tester.getSize(header).height, 48);
      expect(tester.getSize(menu).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(find.text('Weekly review'));
      await tester.tap(menu);
      await tester.tap(find.text('Project notes'));
      expect((opened, menus), (2, 1));
      await show(2);
      expect(tester.getSize(row).height, greaterThan(rowHeight));
      expect(tester.widget<Text>(find.text(excerpt)).maxLines, 2);
      expect(tester.getSize(menu).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
