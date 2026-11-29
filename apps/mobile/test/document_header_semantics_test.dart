import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/design/design.dart';
import 'package:nextcloudnotes/features/editor/document_header.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';

void main() {
  testWidgets('the mobile title action covers only its visible button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(369, 905);
    addTearDown(tester.view.reset);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: OwnTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          appBar: AppBar(title: const Text('Notebook')),
          body: Semantics(
            container: true,
            child: Column(
              children: [
                DocumentHeader(
                  title: 'Draft',
                  favorite: false,
                  collapsed: false,
                  onTitle: () => taps++,
                ),
                Expanded(
                  child: Semantics(
                    container: true,
                    child: const TextField(expands: true, maxLines: null),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final action = find.semantics.byLabel('Title: Draft');
    final button = find.descendant(
      of: find.byType(DocumentHeader),
      matching: find.byType(InkWell),
    );
    final node = action.evaluate().single;
    var bounds = node.rect;
    for (SemanticsNode? part = node; part != null; part = part.parent) {
      final transform = part.transform;
      if (transform != null) {
        bounds = MatrixUtils.transformRect(transform, bounds);
      }
    }
    expect(bounds, tester.getRect(button));
    tester.semantics.tap(action);
    expect(taps, 1);
  });
}
