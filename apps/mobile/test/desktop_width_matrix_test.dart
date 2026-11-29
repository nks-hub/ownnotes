import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/features/category_panel.dart';
import 'package:nextcloudnotes/features/collection/note_list.dart';
import 'package:nextcloudnotes/features/editor.dart';
import 'package:nextcloudnotes/main.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'app_test.dart' show Vault;
import 'notebook_test.dart' show settle;

Future<void> _withOpenNote(
  WidgetTester tester,
  File databaseFile,
  Vault vault,
  Future<void> Function() verify,
) async {
  final runtime = (await tester.runAsync(() async {
    final fresh = !databaseFile.existsSync();
    final database = NotesDatabase(NativeDatabase(databaseFile));
    final runtime = AppRuntime(
      database,
      vault,
      transport: () =>
          MockClient((_) async => throw const SocketException('offline')),
    );
    if (fresh) {
      final account = await runtime.accounts.add(
        LoginCredentials(
          server: ServerBase.parse('https://example.test'),
          loginName: 'demo',
          appPassword: 'fixture',
        ),
      );
      await database
          .into(database.localNotes)
          .insert(
            LocalNotesCompanion.insert(
              id: 'sample',
              accountId: account,
              title: 'Layout sample',
              content: '# Report\n\nSaved paragraph',
              updatedAt: 1,
            ),
          );
    }
    return runtime;
  }))!;
  try {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(runtime)],
        child: const OwnNotesApp(),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Layout sample'));
    await settle(tester);
    await verify();
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    await tester.runAsync(runtime.close);
  }
}

void main() {
  testWidgets(
    'desktop panels reflow at each window width and restore a clamped divider after restart',
    (tester) async {
      final originalPreferences = SharedPreferencesAsyncPlatform.instance;
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = originalPreferences,
      );
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final display = tester.platformDispatcher;
      addTearDown(display.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1920, 900);
      final temp = Directory.systemTemp.createTempSync('ownnotes-widths-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final database = File('${temp.path}/notes.sqlite');
      final vault = Vault();
      final categories = find.byType(CategoryPanel);
      final list = find.byType(NoteListView);
      final editor = find.byType(EditorScreen);
      final body = find.descendant(
        of: editor,
        matching: find.text('Saved paragraph', findRichText: true),
      );

      void checkLayout(
        double logicalWidth,
        int expectedPanes, [
        double textScale = 1,
      ]) {
        expect(
          MediaQuery.textScalerOf(tester.element(editor)).scale(16),
          closeTo(16 * textScale, 0.01),
        );
        expect(body.hitTestable(), findsOneWidget);
        expect(categories, expectedPanes == 3 ? findsOneWidget : findsNothing);
        expect(list, expectedPanes > 1 ? findsOneWidget : findsNothing);
        final document = tester.getRect(editor);
        expect(document.right, closeTo(logicalWidth, 1));
        expect(document.width, greaterThanOrEqualTo(256));
        if (expectedPanes == 1) {
          expect(document.left, closeTo(0, 1));
        } else {
          final notes = tester.getRect(list);
          expect(notes.width, greaterThanOrEqualTo(214));
          expect(notes.right, lessThan(document.left));
          expect(
            find
                .descendant(of: list, matching: find.text('Layout sample'))
                .hitTestable(),
            findsOneWidget,
          );
          if (expectedPanes == 3) {
            expect(tester.getRect(categories).right, lessThan(notes.left));
          } else {
            expect(notes.left, closeTo(0, 1));
          }
        }
        expect(tester.takeException(), isNull);
      }

      late double chosen;
      late Map<String, Object?> saved;
      await _withOpenNote(tester, database, vault, () async {
        const widths = [720.0, 1024.0, 1440.0, 1920.0];
        for (final (scale, panes) in [
          (1.0, [2, 2, 3, 3]),
          (1.5, [1, 2, 2, 2]),
        ]) {
          display.textScaleFactorTestValue = scale;
          for (final (i, width) in widths.indexed) {
            tester.view.physicalSize = Size(width, 900);
            await tester.pumpAndSettle();
            checkLayout(width, panes[i], scale);
          }
        }

        // A 1920 px monitor at 150% density offers 1280 logical pixels.
        display.textScaleFactorTestValue = 1;
        tester.view.devicePixelRatio = 1.5;
        await tester.pumpAndSettle();
        checkLayout(1280, 3);
        tester.view.devicePixelRatio = 1;
        await tester.pumpAndSettle();
        final previous = tester.getSize(list).width;
        await tester.drag(
          find.byKey(const ValueKey('resize-note-list')),
          const Offset(200, 0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        chosen = tester.getSize(list).width;
        expect(chosen, closeTo(previous + 200, 1));
        await settle(tester);
        saved = await SharedPreferencesAsync().getAll();
        expect(saved['notebook.listWidth'], chosen);
      });

      tester.view.physicalSize = const Size(720, 900);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData(saved.cast<String, Object>());
      await _withOpenNote(tester, database, vault, () async {
        checkLayout(720, 2);
        expect(tester.getSize(list).width, closeTo(452, 1));
        expect(tester.getSize(editor).width, closeTo(256, 1));
        tester.view.physicalSize = const Size(1920, 900);
        await tester.pumpAndSettle();
        checkLayout(1920, 3);
        expect(tester.getSize(list).width, closeTo(chosen, 1));
      });
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );
}
