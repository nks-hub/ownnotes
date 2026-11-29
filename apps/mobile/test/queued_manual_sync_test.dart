import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/main.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/transfer_fixtures.dart' show FakeVault;

void main() {
  testWidgets('Sync now runs even if an automatic check is already failing', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 840);
    addTearDown(tester.view.reset);
    final delay = Completer<void>();
    var reads = 0;
    final runtime = (await tester.runAsync(() async {
      final r = AppRuntime(
        NotesDatabase(NativeDatabase.memory()),
        FakeVault(),
        transport: () => MockClient((request) async {
          if (request.url.path.endsWith('/notes')) {
            reads++;
            if (reads == 1) await delay.future;
          }
          return http.Response('{}', 503);
        }),
      );
      await r.accounts.add(
        LoginCredentials(
          server: ServerBase.parse('https://cloud.test'),
          loginName: 'test',
          appPassword: 'test',
        ),
      );
      return r;
    }))!;
    addTearDown(runtime.close);
    Future<void> pumpUntil(bool Function() ready) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 80 && !ready(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      expect(ready(), isTrue);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(runtime)],
        child: const OwnNotesApp(),
      ),
    );
    await pumpUntil(
      () => reads == 1 && find.byTooltip('More options').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('More options'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    delay.complete();
    await pumpUntil(
      () => find
          .text('Synchronization failed. Local notes are preserved.')
          .evaluate()
          .isNotEmpty,
    );
    expect(reads, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
