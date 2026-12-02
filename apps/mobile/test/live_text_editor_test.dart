import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/design/design.dart';
import 'package:nextcloudnotes/features/editor.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/transfer_fixtures.dart' show FakeVault;

// Widget tests normally replace HTTP with a client that always returns 400.
class _LiveHttp extends HttpOverrides {}

AppRuntime _runtime() => AppRuntime(
  NotesDatabase(NativeDatabase.memory()),
  FakeVault(),
  transport: () => IOClient(_LiveHttp().createHttpClient(null)),
  serverChecks: true,
);

Future<LocalNote> _local(AppRuntime runtime, String accountId, int fileId) =>
    (runtime.database.select(runtime.database.localNotes)..where(
          (n) => n.accountId.equals(accountId) & n.remoteId.equals(fileId),
        ))
        .getSingle();

Future<int> _edit(AppRuntime runtime, LocalNote note, String content) =>
    runtime.database.saveDraft(
      accountId: note.accountId,
      id: note.id,
      revision: note.revision,
      title: note.title,
      content: content,
      category: note.category,
      favorite: note.favorite,
    );

/// Opt in with OWNNOTES_LIVE_TEXT_BROWSER=1 and two dedicated test accounts.
/// The web peer needs Python with Playwright and a Chromium installation.
void main() {
  final env = Platform.environment;
  final live = env['OWNNOTES_LIVE_TEXT_BROWSER'] == '1';
  if (live) {
    LiveTestWidgetsFlutterBinding().framePolicy =
        LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  }
  testWidgets(
    'a Windows editor and a shared web editor write in the same paragraph',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final runtime = _runtime();
      addTearDown(runtime.close);
      const first = 'First paragraph';
      const other = '- [ ] Keep this task';
      final fixture = (await tester.runAsync(() async {
        final accountId = await runtime.accounts.add(
          LoginCredentials(
            server: ServerBase.parse(env['OWNNOTES_LIVE_URL']!),
            loginName: env['OWNNOTES_LIVE_USER']!,
            appPassword: env['OWNNOTES_LIVE_PASSWORD']!,
          ),
        );
        final account = (await runtime.database.account(accountId))!;
        final api = await runtime.clientFor(account);
        final shareClient = await runtime.sharingFor(account);
        final note =
            await api.create(
                  title: 'coedit-${DateTime.now().microsecondsSinceEpoch}',
                  content: '$first\n\n$other\n- ',
                )
                as RemoteNote;
        addTearDown(() => api.delete(note.id));
        final share = await shareClient.shareWithUser(
          note.internalPath!,
          env['OWNNOTES_LIVE_USER2']!,
        );
        addTearDown(() => shareClient.unshare(share.id));
        await runtime.sync.sync(accountId);
        final local = await _local(runtime, accountId, note.id);
        expect(local.sharedByMe, isTrue);
        return (local, api, shareClient, note);
      }))!;
      final (note, api, sharing, original) = fixture;
      printOnFailure('Created and synchronized a disposable shared note.');
      final peer = (await tester.runAsync(() async {
        final process = await Process.start(env['PYTHON'] ?? 'python', [
          'test/support/text_web_peer.py',
          '${original.id}',
        ]);
        final lines = StreamIterator(
          process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
        );
        final errors = process.stderr.drain<void>();
        Future<Map<String, dynamic>> next() async {
          if (!await lines.moveNext().timeout(const Duration(seconds: 75))) {
            throw StateError('Browser peer exited before replying');
          }
          return jsonDecode(lines.current) as Map<String, dynamic>;
        }

        Future<void> close() async {
          await process.stdin.close();
          final exit = await process.exitCode.timeout(
            const Duration(seconds: 25),
          );
          await lines.cancel();
          await errors;
          expect(exit, 0, reason: 'Close the web editing session');
        }

        addTearDown(close);
        expect(await next(), {'ready': true});
        final lock = await sharing.fileLock(
          original.internalPath!,
          original.id,
        );
        expect(lock.kind, NoteLockKind.app);
        return (Map<String, String> command) async {
          process.stdin.writeln(jsonEncode(command));
          await process.stdin.flush();
          return next();
        };
      }))!;
      printOnFailure('The browser editor acquired the Text app lock.');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [runtimeProvider.overrideWithValue(runtime)],
          child: MaterialApp(
            theme: OwnTheme.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: EditorScreen(note: note),
          ),
        ),
      );
      await tester.pump();
      final body = find.widgetWithText(TextField, first);
      expect(body, findsOneWidget);
      const merged = 'Native First paragraph web';
      await tester.runAsync(() async {
        expect(
          await peer({'action': 'append', 'paragraph': first, 'text': ' web'}),
          {'appended': true},
        );
      });
      await tester.enterText(body, 'Native $first');
      await tester.pump(const Duration(milliseconds: 400));
      printOnFailure('Entered text in the native editor.');
      await tester.runAsync(() async {
        final db = runtime.database;
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        while (true) {
          final local = (await db.note(note.accountId, note.id))!;
          if (local.syncState == 'clean' && local.content.contains(merged)) {
            break;
          }
          if (local.syncState == 'needsDecision' ||
              DateTime.now().isAfter(deadline)) {
            fail(
              'Editor autosave ended in ${local.syncState} (${local.uploadProblem})',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        printOnFailure('The native synchronization completed.');
        expect(await peer({'action': 'wait', 'text': merged}), {
          'observed': true,
        });
        final stored = await api.get(original.id) as RemoteNote;
        expect(stored.content, contains(merged));
        expect(stored.content, contains(other));
      });
      await tester.pump();
      expect(find.widgetWithText(TextField, merged), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      // The recipient edits its incoming share in a second native store.
      // Both drafts start at the same revision while the browser remains open.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
      );
      final recipient = _runtime();
      addTearDown(recipient.close);
      final recipientId = await recipient.accounts.add(
        LoginCredentials(
          server: ServerBase.parse(env['OWNNOTES_LIVE_URL']!),
          loginName: env['OWNNOTES_LIVE_USER2']!,
          appPassword: env['OWNNOTES_LIVE_PASSWORD2']!,
        ),
      );
      await recipient.sync.sync(recipientId);
      final received = await _local(recipient, recipientId, original.id);
      expect(received.sharedWithMe, isTrue);
      expect(received.content, contains(merged));
      final owner = await _local(runtime, note.accountId, original.id);
      await _edit(
        recipient,
        received,
        received.content.replaceFirst(merged, '$merged B'),
      );
      await _edit(
        runtime,
        owner,
        owner.content.replaceFirst(merged, '$merged A'),
      );
      Future<void> syncBoth() => Future.wait([
        runtime.sync.sync(note.accountId),
        recipient.sync.sync(recipientId),
      ]);
      await syncBoth();
      final saved = await api.get(original.id) as RemoteNote;
      final finalText = saved.content.split('\n').first;
      expect(finalText, isIn(['$merged A B', '$merged B A']));
      expect(await peer({'action': 'wait', 'text': finalText}), {
        'observed': true,
      });
      await syncBoth();
      for (final copy in [
        await _local(recipient, recipientId, original.id),
        await _local(runtime, note.accountId, original.id),
      ]) {
        expect(copy.syncState, 'clean', reason: copy.uploadProblem);
        expect(copy.content, contains(finalText));
        expect(copy.content, contains(other));
        expect(copy.content, matches(RegExp(r'\n[-*+]\s*$')));
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    skip: !live,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
