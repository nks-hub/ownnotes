import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nextcloudnotes/data/runtime.dart';
import 'package:nextcloudnotes/features/updates/desktop_update_widgets.dart';
import 'package:nextcloudnotes/features/updates/desktop_updates.dart';
import 'package:nextcloudnotes/features/updates/update_check_service.dart';
import 'package:nextcloudnotes/l10n/app_localizations.dart';
import 'package:nextcloudnotes/main.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'app_test.dart' show Vault;
import 'settings_accounts_test.dart' show settle;

class _CountingUpdates extends DesktopUpdates {
  var checks = 0;

  @override
  Future<void> check() async {
    checks++;
  }
}

void main() {
  testWidgets(
    'a failed update offers the official release for manual download',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final releasePage = Uri.https(
        'github.com',
        '/nks-hub/ownnotes/releases/tag/v1.0.0',
      );
      final update = UpdateAvailable(
        buildNumber: 999,
        name: 'Test release',
        releaseUri: releasePage,
        installerAssetUri: Uri.https('example.invalid', '/setup.exe'),
        sha256SumsAssetUri: Uri.https('example.invalid', '/SHA256SUMS'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopUpdatesProvider.overrideWith(
              (_) => _CountingUpdates()
                ..automatic = true
                ..result = update,
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: DesktopUpdateHost(
                prepare: () async => true,
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.textContaining('Test release'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install update'));
      await tester.pumpAndSettle();
      expect(find.text('The update could not be installed.'), findsOneWidget);
      expect(find.text('Download manually'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('desktop checks default to on and remember an explicit opt-out', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    if (previous != null) {
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    }
    final container = ProviderContainer(
      overrides: [
        desktopUpdatesProvider.overrideWith((_) => _CountingUpdates()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: DesktopUpdatesButton()),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Check for updates'));
    await tester.pumpAndSettle();
    final service = container.read(desktopUpdatesProvider);
    expect(service.loaded, isTrue);
    expect(service.automatic, isTrue);
    expect((service as _CountingUpdates).checks, 1);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(service.automatic, isFalse);
    final reopened = ProviderContainer();
    addTearDown(reopened.dispose);
    final restored = reopened.read(desktopUpdatesProvider);
    await tester.pumpAndSettle();
    expect(restored.loaded, isTrue);
    expect(restored.automatic, isFalse);
    expect(find.byType(ListTile), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets(
    'mobile never creates the desktop updater on startup, resume or in settings',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(411, 800);
      addTearDown(tester.view.reset);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      if (previous != null) {
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      }
      await SharedPreferencesAsync().setBool(
        'desktop.automaticUpdateChecks',
        true,
      );
      final (runtime, account) = (await tester.runAsync(() async {
        final runtime = AppRuntime(
          NotesDatabase(NativeDatabase.memory()),
          Vault(),
          transport: () => MockClient((_) async => http.Response('[]', 200)),
        );
        await runtime.accounts.add(
          LoginCredentials(
            server: ServerBase.parse('https://example.invalid'),
            loginName: 'Preview',
            appPassword: 'test',
          ),
        );
        return (runtime, (await runtime.database.watchAccounts().first).single);
      }))!;
      addTearDown(runtime.close);
      final accounts = StreamController<List<Account>>()..add([]);
      addTearDown(accounts.close);
      var updaterReads = 0;
      void noUpdate() {
        expect(
          updaterReads,
          0,
          reason: 'Even creating the provider can start a check.',
        );
        expect(find.byTooltip('Check for updates'), findsNothing);
        expect(find.text('Check for updates'), findsNothing);
        expect(find.textContaining('Mobile regression release'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            runtimeProvider.overrideWithValue(runtime),
            accountsProvider.overrideWith((_) => accounts.stream),
            desktopUpdatesProvider.overrideWith((_) {
              updaterReads++;
              return DesktopUpdates()
                ..automatic = true
                ..result = UpdateAvailable(
                  buildNumber: 9999,
                  name: 'Mobile regression release',
                  releaseUri: Uri.https('example.invalid', '/release'),
                );
            }),
          ],
          child: const OwnNotesApp(),
        ),
      );
      await settle(tester);
      expect(find.text('Connect your Nextcloud account.'), findsOneWidget);
      noUpdate();
      accounts.add([account]);
      await settle(tester);
      expect(find.byTooltip('More options'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(minutes: 16));
      await settle(tester);
      noUpdate();
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Settings').last);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.byIcon(Icons.info_outline),
        400,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('OwnNotes'), findsOneWidget);
      noUpdate();
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
