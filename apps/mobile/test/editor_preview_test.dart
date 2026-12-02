import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:nextcloudnotes/core/markdown/live_styling.dart';
import 'package:nextcloudnotes/core/markdown/markdown_document.dart';
import 'package:nextcloudnotes/features/editor/inline_block.dart';
import 'package:nextcloudnotes/features/editor/preview_segments.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/features/editor.dart';
import 'package:nextcloudnotes/main.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Vault implements CredentialVault {
  final entries = <String, String>{};
  @override
  Future<void> write(String reference, String password) async {
    entries[reference] = password;
  }

  @override
  Future<String?> read(String reference) async => entries[reference];
  @override
  Future<void> delete(String reference) async {
    entries.remove(reference);
  }

  @override
  Future<Set<String>> references() async => entries.keys.toSet();
}

const _content =
    '# Title\n\nfirst line\n\nsecond **banana** line\n\n- [ ] task';

Future<void> _openPreview(WidgetTester tester, {bool readonly = false}) async {
  await _openEditor(tester, readonly: readonly);
}

/// Opens the only note in its rendered view.
Future<AppRuntime> _openEditor(
  WidgetTester tester, {
  bool readonly = false,
  String content = _content,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final note = {
    'id': 7,
    'etag': 'etag1',
    'title': 'Doc',
    'content': content,
    'category': '',
    'favorite': false,
    'readonly': readonly,
    'modified': 10,
  };
  final runtime = (await tester.runAsync(
    () async => AppRuntime(
      NotesDatabase(NativeDatabase.memory()),
      _Vault(),
      transport: () => MockClient(
        (r) async => http.Response(
          jsonEncode(r.url.pathSegments.last == 'notes' ? [note] : note),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    ),
  ))!;
  addTearDown(runtime.close);
  await tester.runAsync(
    () => runtime.accounts.add(
      LoginCredentials(
        server: ServerBase.parse('https://cloud.test'),
        loginName: 'test',
        appPassword: 'secret',
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [runtimeProvider.overrideWithValue(runtime)],
      child: const OwnNotesApp(),
    ),
  );
  await _settle(tester);
  await tester.tap(find.text('Doc'));
  await _settle(tester);
  return runtime;
}

Future<void> _settle(WidgetTester tester) => tester.runAsync(() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 100));
  }
});

Finder get _sourceField =>
    find.byWidgetPredicate((w) => w is TextField && w.expands);

Future<LocalNote> currentRow(AppRuntime runtime) async {
  final db = runtime.database;
  final account = (await db.watchAccounts().first).single;
  return (await db.watchNotes(account.id).first).single;
}

void main() {
  // Unreadable preferences keep the app lock closed; tests need a store.
  setUpAll(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('highlighter styles headings, bold, code and tasks', () {
    const text = '## Head\n**b** and `c`\n- [x] done\n```\n**no**\n```';
    final spans = markdownSpans(
      text,
      const TextStyle(fontSize: 16),
      dim: Colors.grey,
      accent: Colors.blue,
    );
    expect(spans.map((s) => s.text).join(), text);
    TextSpan span(String t) => spans.firstWhere((s) => s.text == t);
    expect(span('Head').style!.fontWeight, FontWeight.w600);
    expect(span('Head').style!.fontSize, greaterThan(16));
    expect(span('##').style!.color, Colors.grey);
    expect(span('b').style!.fontWeight, FontWeight.bold);
    expect(span('c').style!.fontFamily, monoFontFamily);
    expect(span('[x]').style!.color, Colors.blue);
    expect(span('done').style!.decoration, TextDecoration.lineThrough);
    expect(span('**no**').style!.fontFamily, monoFontFamily);
  });

  test(
    'inline IME composition maps to the document and a stale field cannot overwrite a replacement',
    () {
      final document = MarkdownTextController(
        text: 'before\n\nafterword\n\nend',
      );
      final block = InlineBlock(document);
      addTearDown(document.dispose);
      addTearDown(block.dispose);
      block.open(const SourceRange(8, 17), 10);
      block.field.value = const TextEditingValue(
        text: 'fresh',
        selection: TextSelection(baseOffset: 4, extentOffset: 1),
        composing: TextRange(start: 1, end: 4),
      );
      expect(document.text, 'before\n\nfresh\n\nend');
      expect(
        document.selection,
        const TextSelection(baseOffset: 12, extentOffset: 9),
      );
      expect(document.value.composing, const TextRange(start: 9, end: 12));
      block.close();
      expect(document.value.composing, TextRange.empty);
      block.open(const SourceRange(8, 13), 10);
      document.text = 'whole note replaced';
      expect(block.range, isNull);
      block.field.text = 'old keyboard event';
      expect(document.text, 'whole note replaced');
    },
  );

  test('source offset follows the tapped word', () {
    expect(sourceOffsetFor(_content, 'banana', 'banana line'), 30);
    expect(sourceOffsetFor(_content, 'first', 'first line'), 9);
  });

  test('task marks follow the renderer, not the look of a line', () {
    const text =
        'intro\n\n    - [ ] indented code\n\n- [ ] a\n\n> - [ ] quoted\n\n'
        '````\n```\n- [ ] fenced\n````\n\n~~~\n- [ ] tilde\n~~~\n- [x] last';
    final marks = taskMarks(text);
    expect(marks.map((i) => text.substring(i - 1, i + 2)), [
      '[ ]',
      '[ ]',
      '[x]',
    ]);
    expect(text.substring(marks[1] + 2), startsWith(' quoted'));
    expect(taskMarks('1. [ ] one\n2. [x] two'), hasLength(2));
  });

  test('an interactive opening block stays rendered', () {
    for (final source in [
      '- [ ] task',
      'Read [the note](https://example.com)',
      'See https://example.com',
      '![Photo](.attachments.1/photo.png)',
      '| column |\n| --- |\n| entry |',
      '::: info\nBody\n:::',
    ]) {
      expect(initialEditingRange(source), isNull, reason: source);
    }
  });

  testWidgets('a note opens ready for typing with its other blocks rendered', (
    tester,
  ) async {
    final runtime = await _openEditor(
      tester,
      content: 'Start here\n\n- [ ] task',
    );
    final first = find.widgetWithText(TextField, 'Start here');
    expect(tester.widget<TextField>(first).focusNode!.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(_sourceField, findsNothing);
    await tester.enterText(first, 'Changed');
    await _settle(tester);
    expect(find.byType(Checkbox), findsOneWidget);
    final row = (await tester.runAsync(() => currentRow(runtime)))!;
    expect(row.content, 'Changed\n\n- [ ] task');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  for (final (kind, block) in [
    ('paragraph', 'One\nTwo\nThree'),
    ('list', '- One\n  **Two**\n- Three'),
  ]) {
    testWidgets('$kind keeps three lines before and after a tap', (
      tester,
    ) async {
      final source = '# Header\n\n$block';
      final runtime = await _openEditor(tester, content: source);

      Offset insideWord(String word) {
        final field = find.byWidgetPredicate(
          (w) => w is EditableText && w.controller.text.contains(word),
        );
        final state = tester.state<EditableTextState>(field);
        final at = state.widget.controller.text.indexOf(word) + 1;
        final render = state.renderEditable;
        final caret = render.getLocalRectForCaret(TextPosition(offset: at));
        return render.localToGlobal(Offset(caret.left + .1, caret.center.dy));
      }

      void expectThreeLines() {
        final second = insideWord('Two').dy;
        expect(insideWord('One').dy, lessThan(second));
        expect(insideWord('Three').dy, greaterThan(second));
      }

      expectThreeLines();
      await tester.tapAt(insideWord('Two'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, block),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection.baseOffset, block.indexOf('Two') + 1);
      expectThreeLines();
      await tester.tap(find.byTooltip('Preview'));
      await _settle(tester);
      expectThreeLines();
      final row = (await tester.runAsync(() => currentRow(runtime)))!;
      expect(row.content, source);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('tap places the caret without moving the formatting toolbar', (
    tester,
  ) async {
    await _openPreview(tester);
    final format = find.byTooltip('Format');
    final bounds = tester.getRect(format);
    final body = find.descendant(
      of: find.byType(EditorScreen),
      matching: find.byType(ListView),
    );
    final bodyBounds = tester.getRect(body);
    final taskBefore = tester.getTopLeft(find.byType(Checkbox));
    await tester.tap(find.textContaining('first line', findRichText: true));
    await _settle(tester);
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'first line'),
    );
    expect(field.controller!.selection.baseOffset, inInclusiveRange(0, 10));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(tester.getRect(format), bounds);
    expect(tester.getRect(body), bodyBounds);
    expect(
      tester.getTopLeft(find.byType(Checkbox)).dy,
      closeTo(taskBefore.dy, 1),
    );
    expect(find.byTooltip('Preview'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('edit button opens the source and the checkbox keeps preview', (
    tester,
  ) async {
    await _openPreview(tester);
    await tester.tap(find.byType(Checkbox));
    await _settle(tester);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tester.tap(find.byTooltip('Edit source'));
    await _settle(tester);
    expect(_sourceField, findsOneWidget);
    expect(
      tester.widget<TextField>(_sourceField).controller!.text,
      contains('- [x] task'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('a toolbar command can start editing a rendered block', (
    tester,
  ) async {
    await _openEditor(tester, content: '## Heading');
    expect(_sourceField, findsNothing);
    await tester.tap(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Heading 1'));
    await _settle(tester);
    final heading = tester.widget<TextField>(
      find.widgetWithText(TextField, '# Heading'),
    );
    expect(heading.focusNode!.hasFocus, isTrue);
    expect(_sourceField, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'tap places the caret inside the second formatted word and at line end',
    (tester) async {
      const raw = 'repeatable **repeatable**.';
      const plain = 'repeatable repeatable.';
      await _openEditor(tester, content: raw);
      for (final (visible, expected) in [
        (
          plain.lastIndexOf('repeatable') + 5,
          raw.lastIndexOf('repeatable') + 5,
        ),
        (plain.length, raw.length),
      ]) {
        final rendered = find.byWidgetPredicate(
          (w) => w is EditableText && w.controller.text == plain,
        );
        final paragraph = tester
            .state<EditableTextState>(rendered)
            .renderEditable;
        final caret = paragraph.getLocalRectForCaret(
          TextPosition(offset: visible),
        );
        await tester.tapAt(
          paragraph.localToGlobal(Offset(caret.left + .1, caret.center.dy)),
        );
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(
          find.widgetWithText(TextField, raw),
        );
        expect(
          field.controller!.selection,
          TextSelection.collapsed(offset: expected),
        );
        await tester.tap(find.byTooltip('Preview'));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'edits only the tapped block, including tools, code, line endings and navigation',
    (tester) async {
      const initial =
          '# Header\r\n\r\nkeep **markup**\r\n\r\nedit me\r\n\r\n```dart\r\n- [ ] literal\r\n```\r\n\r\n- [ ] actual';
      final runtime = await _openEditor(tester, content: initial);
      expect(_sourceField, findsNothing);
      expect(find.text('Header', findRichText: true), findsOneWidget);
      final paragraph = find.text('edit me', findRichText: true);
      await tester.tap(paragraph);
      await _settle(tester);
      final field = find.widgetWithText(TextField, 'edit me');
      final controller = tester.widget<TextField>(field).controller!;
      final header = find.byWidgetPredicate(
        (w) => w is MarkdownBody && w.data == '# Header',
      );
      final headerBeforeTyping = tester.widget(header);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      await tester.tap(find.byTooltip('Format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bold'));
      await _settle(tester);
      expect(controller.text, '**edit** me');
      expect(tester.widget(header), same(headerBeforeTyping));
      expect(find.text('Header', findRichText: true), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(controller.text, 'edit me');
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(controller.text, '**edit** me');
      final task = find.byType(Checkbox);
      await tester.ensureVisible(task);
      await tester.tap(task);
      await _settle(tester);
      expect(tester.widget<Checkbox>(task).value, isTrue);
      expect(controller.text, '**edit** me');
      await tester.tap(task);
      await _settle(tester);
      await tester.tap(find.byTooltip('Preview'));
      await _settle(tester);
      expect(find.byType(TextField), findsNothing);

      final literal = find.textContaining('literal', findRichText: true);
      await tester.ensureVisible(literal);
      await tester.tap(literal);
      await _settle(tester);
      final code = find.byWidgetPredicate(
        (w) => w is TextField && w.controller!.text.startsWith('```dart'),
      );
      expect(
        tester.widget<TextField>(code).controller!.text,
        '```dart\r\n- [ ] literal\r\n```',
      );
      await tester.enterText(code, '```dart\r\n- [x] still code\r\n```');
      await tester.tap(find.byTooltip('Preview'));
      await _settle(tester);
      final checkbox = find.byType(Checkbox);
      expect(checkbox, findsOneWidget);
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await _settle(tester);
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);

      await tester.ensureVisible(paragraph);
      await tester.tap(paragraph);
      await _settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, '**edit** me'),
        'one\n\nnew paragraph',
      );
      await tester.pageBack();
      await _settle(tester);
      final row = (await tester.runAsync(() => currentRow(runtime)))!;
      expect(
        row.content,
        initial
            .replaceFirst('edit me', 'one\n\nnew paragraph')
            .replaceFirst('[ ] literal', '[x] still code')
            .replaceFirst('[ ] actual', '[x] actual'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'an inline edit follows a remote change before its block and stops on read-only',
    (tester) async {
      final runtime = await _openEditor(
        tester,
        content: 'before\n\nbody\n\nafter',
      );
      await tester.tap(find.text('body', findRichText: true));
      await _settle(tester);
      final field = find.widgetWithText(TextField, 'body');
      await tester.enterText(field, 'local body');
      await tester.runAsync(() async {
        final db = runtime.database;
        final row = await currentRow(runtime);
        await (db.update(
          db.localNotes,
        )..where((n) => n.id.equals(row.id))).write(
          LocalNotesCompanion(
            content: const Value('remote prefix\n\nbody\n\nafter'),
            revision: Value(row.revision + 1),
          ),
        );
      });
      await _settle(tester);
      expect(find.widgetWithText(TextField, 'local body'), findsOneWidget);
      expect(find.text('remote prefix', findRichText: true), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'local body'),
        'typed again',
      );
      await _settle(tester);
      final row = (await tester.runAsync(() => currentRow(runtime)))!;
      expect(row.content, 'remote prefix\n\ntyped again\n\nafter');
      await tester.runAsync(
        () => runtime.database
            .update(runtime.database.localNotes)
            .write(const LocalNotesCompanion(readonly: Value(true))),
      );
      await _settle(tester);
      expect(find.widgetWithText(TextField, 'typed again'), findsNothing);
      await tester.tap(find.text('typed again', findRichText: true));
      await _settle(tester);
      expect(find.byType(TextField), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a pull overlapping unsaved typing becomes a decision', (
    tester,
  ) async {
    final runtime = await _openEditor(tester);
    await tester.tap(find.byTooltip('Edit source'));
    await _settle(tester);
    await tester.enterText(_sourceField, '# Title\n\nmine');
    await tester.runAsync(() async {
      final db = runtime.database;
      final row = await currentRow(runtime);
      await (db.update(db.localNotes)..where((n) => n.id.equals(row.id))).write(
        LocalNotesCompanion(
          content: const Value('# Title\n\ntheirs'),
          baseContent: const Value('# Title\n\ntheirs'),
          revision: Value(row.revision + 1),
        ),
      );
    });
    await _settle(tester);
    await _settle(tester);
    expect(
      tester.widget<TextField>(_sourceField).controller!.text,
      '# Title\n\nmine',
    );
    final row = (await tester.runAsync(() => currentRow(runtime)))!;
    expect(row.syncState, 'needsDecision');
    expect(row.content, '# Title\n\nmine');
    expect(find.text('Resolve synchronization'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('a permission change reaches the open editor', (tester) async {
    final runtime = await _openEditor(tester);
    await tester.tap(find.byTooltip('Edit source'));
    await _settle(tester);
    expect(tester.widget<TextField>(_sourceField).readOnly, isFalse);
    await tester.runAsync(() async {
      final db = runtime.database;
      await db
          .update(db.localNotes)
          .write(const LocalNotesCompanion(readonly: Value(true)));
    });
    await _settle(tester);
    expect(tester.widget<TextField>(_sourceField).readOnly, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('read-only note stays read-only in preview', (tester) async {
    await _openPreview(tester, readonly: true);
    expect(find.byType(FloatingActionButton), findsNothing);
    await tester.tap(find.textContaining('first line', findRichText: true));
    await _settle(tester);
    expect(find.byTooltip('Edit source'), findsOneWidget);
    expect(_sourceField, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
