import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/design/theme.dart';
import 'package:nextcloudnotes/features/login_view.dart';
import 'package:nextcloudnotes/features/settings/settings_layout.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';

void main() {
  testWidgets(
    'login reflows at large text and keeps the address editable',
    (tester) async {
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      Future<void> show(double factor) async {
        final scaler = TextScaler.linear(factor);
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
              body: LoginEntry(
                serverController: controller,
                serverFocus: focus,
                busy: false,
                phase: LoginPhase.entry,
                reauthentication: false,
                errorMessage: null,
                onConnect: () {},
                onScan: null,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final title = find.text('Your notes, one app');
      final field = find.byType(TextField);
      await show(1);
      expect(
        tester.getRect(field).left,
        greaterThan(tester.getRect(title).right),
      );
      await tester.enterText(field, 'https://example.org');
      await show(2);
      expect(
        tester.getRect(field).top,
        greaterThan(tester.getRect(title).bottom),
      );
      await tester.ensureVisible(find.text('Continue'));
      expect(find.text('Continue').hitTestable(), findsOneWidget);
      expect(controller.text, 'https://example.org');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the setting slider wraps without shrinking its label at 200% text',
    (tester) async {
      for (final factor in [1.0, 2.0]) {
        final scaler = TextScaler.linear(factor);
        await tester.pumpWidget(
          MaterialApp(
            theme: OwnTheme.light(scaler),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: scaler),
                child: Scaffold(
                  appBar: AppBar(title: const Text('Settings')),
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 550,
                      child: FontSizeControl(
                        label: 'Font size',
                        value: 16,
                        onChanged: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = tester.getRect(find.text('Font size'));
        final slider = tester.getRect(find.byType(Slider));
        if (factor == 1) {
          expect(slider.left, greaterThan(label.right));
          expect(tester.getSize(find.byType(AppBar)).height, 44);
        } else {
          expect(slider.top, greaterThanOrEqualTo(label.bottom));
          expect(tester.getSize(find.byType(AppBar)).height, greaterThan(44));
        }
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
