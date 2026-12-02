import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/design/design.dart';
import 'package:nextcloudnotes/features/editor.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/transfer_fixtures.dart' show FakeVault;

void main() {
  testWidgets('rename keeps the title on write failure and saves on retry', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (runtime, note) = (await tester.runAsync(() async {
      final db = NotesDatabase(NativeDatabase.memory());
      final runtime = AppRuntime(db, FakeVault());
      final account = await runtime.accounts.add(
        LoginCredentials(
          server: ServerBase.parse('https://cloud.test'),
          loginName: 'user',
          appPassword: 'test',
        ),
      );
      final id = await db.createDraft(
        account,
        title: 'Meeting',
        content: 'Agenda',
      );
      await db.customStatement(
        "CREATE TRIGGER reject_title BEFORE UPDATE OF title ON local_notes "
        "BEGIN SELECT RAISE(FAIL, 'test write failure'); END",
      );
      return (runtime, (await db.note(account, id))!);
    }))!;
    addTearDown(runtime.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(runtime)],
        child: MaterialApp(
          theme: OwnTheme.light(),
          locale: const Locale('cs'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EditorScreen(note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meeting'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    await tester.enterText(find.widgetWithText(TextField, 'Meeting'), 'Porada');
    final save = find.widgetWithText(TextButton, 'Uložit').hitTestable();

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Nepodařilo se uložit v tomto zařízení'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Porada'), findsOneWidget);
    final db = runtime.database;
    expect(
      (await tester.runAsync(() => db.note(note.accountId, note.id)))!.title,
      'Meeting',
    );
    await tester.runAsync(
      () => db.customStatement('DROP TRIGGER reject_title'),
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Podrobnosti'), findsNothing);
    expect(
      (await tester.runAsync(() => db.note(note.accountId, note.id)))!.title,
      'Porada',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
