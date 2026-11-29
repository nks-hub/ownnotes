import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/design/design.dart';
import 'package:nextcloudnotes/features/editor/edit_history.dart';
import 'package:nextcloudnotes/features/editor/format_dock.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';

void main() {
  testWidgets(
    'desktop attachment menu offers local files without a camera action',
    (tester) async {
      final text = TextEditingController();
      final history = EditHistory(text);
      addTearDown(() {
        history.dispose();
        text.dispose();
      });
      AttachKind? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: OwnTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: FormattingDock(
              history: history,
              onCommand: (_) {},
              onAttach: (kind) {
                selected = kind;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Attach'));
      await tester.pumpAndSettle();
      expect(find.text('Camera'), findsNothing);
      expect(find.text('Photo'), findsOneWidget);
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      expect(selected, AttachKind.file);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );
}
