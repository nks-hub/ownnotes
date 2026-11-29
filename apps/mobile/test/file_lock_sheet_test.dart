import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
  testWidgets('file lock opens from the mobile editor without uploading the draft', (
    tester,
  ) async {
    final shared = defaultTargetPlatform == TargetPlatform.iOS;
    var offline = shared, locked = false;
    final writes = <String>[];
    var noteReads = 0;
    final path = shared ? '/Shared.md' : '/Notes/A.md';
    Future<http.Response> handle(http.Request r) async {
      if (offline) throw http.ClientException('offline');
      if (r.method == 'GET' && r.url.path.endsWith('/notes/7')) {
        noteReads++;
        return http.Response(
          jsonEncode({
            'id': 7,
            'etag': 'notes',
            'title': 'A',
            'content': 'server text',
            'category': '',
            'favorite': false,
            'readonly': false,
            'modified': 1,
            'internalPath': path,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(r.url.path, '/remote.php/dav/files/test$path');
      if (r.method == 'PROPFIND') {
        final state = shared
            ? '<n:lock>1</n:lock><n:lock-owner-type>1</n:lock-owner-type><n:lock-owner-editor>Office</n:lock-owner-editor>'
            : locked
            ? '<n:lock>1</n:lock><n:lock-owner-type>0</n:lock-owner-type><n:lock-owner>test</n:lock-owner>'
            : '<n:lock/>';
        return http.Response(
          '<d:multistatus xmlns:d="DAV:" xmlns:o="http://owncloud.org/ns" xmlns:n="http://nextcloud.org/ns">'
          '<d:response><d:href>${r.url.path}</d:href><d:propstat><d:prop><o:fileid>7</o:fileid><o:permissions>RGW</o:permissions>'
          '<d:getetag>"v${locked ? 2 : 1}"</d:getetag>$state</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
          207,
        );
      }
      writes.add(r.method);
      locked = r.method == 'LOCK';
      return http.Response('', 200);
    }

    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 840);
    addTearDown(tester.view.reset);
    final runtime = AppRuntime(
      NotesDatabase(NativeDatabase.memory()),
      FakeVault(),
      transport: () => MockClient(handle),
    );
    addTearDown(runtime.close);
    final note = (await tester.runAsync(() async {
      await runtime.accounts.add(
        LoginCredentials(
          server: ServerBase.parse('https://cloud.test'),
          loginName: 'test',
          appPassword: 'test',
        ),
      );
      final account = (await runtime.database.watchAccounts().first).single;
      await runtime.database
          .into(runtime.database.localNotes)
          .insert(
            LocalNotesCompanion.insert(
              id: 'note',
              accountId: account.id,
              title: 'A',
              content: 'original',
              updatedAt: 1,
              remoteId: const Value(7),
              kind: Value(shared ? 'shared' : 'note'),
              davPath: Value(shared ? path : null),
              etag: const Value('before'),
            ),
          );
      return (await runtime.database.note(account.id, 'note'))!;
    }))!;
    Future<void> see(String label) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 70 && find.text(label).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 35));
        }
      });
      expect(find.text(label), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
    }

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
    await tester.tap(find.byTooltip('Edit source'));
    await tester.pumpAndSettle();
    final source = find.byWidgetPredicate((w) => w is TextField && w.expands);
    await tester.enterText(source, 'new local draft');
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('File lock'));
    await tester.tap(find.text('File lock'));
    await tester.pump(const Duration(milliseconds: 350));
    if (shared) {
      await see('Connect to the server to check the lock.');
      expect(find.text('Lock file'), findsNothing);
      offline = false;
      await tester.tap(find.text('Refresh lock status'));
      await see('Locked by an application.');
      expect(find.text('Office'), findsOneWidget);
      expect(find.text('Unlock file'), findsNothing);
      expect(noteReads, 0);
    } else {
      await see('Lock file');
      await tester.tap(find.text('Lock file'));
      await see('You locked this file.');
      await tester.tap(find.text('Unlock file'));
      await see('The file is unlocked.');
    }
    expect(writes, shared ? isEmpty : ['LOCK', 'UNLOCK']);
    Navigator.of(tester.element(find.text('Refresh lock status'))).pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(source).controller!.text,
      'new local draft',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
