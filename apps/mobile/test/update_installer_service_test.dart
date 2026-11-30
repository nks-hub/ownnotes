import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nextcloudnotes/features/updates/update_check_service.dart';
import 'package:nextcloudnotes/features/updates/update_installer_service.dart';

void main() {
  late Directory temporaryDirectory;
  const installerName = 'OwnNotes-0.1.0-63-windows-x64-setup.exe';
  final installerUri = Uri.parse(
    'https://github.com/nks-hub/ownnotes/releases/download/'
    'v0.1.0%2B63/$installerName',
  );
  final sumsUri = Uri.parse(
    'https://github.com/nks-hub/ownnotes/releases/download/'
    'v0.1.0%2B63/SHA256SUMS',
  );
  final installerBytes = utf8.encode(
    'fake OwnNotes installer bytes for the update installer test suite',
  );
  final installerHash = sha256.convert(installerBytes).toString();

  UpdateAvailable release({Uri? installer, Uri? sums}) => UpdateAvailable(
    buildNumber: 63,
    name: 'Build 63',
    releaseUri: Uri.parse(
      'https://github.com/nks-hub/ownnotes/releases/tag/v0.1.0%2B63',
    ),
    installerAssetUri: installer ?? installerUri,
    sha256SumsAssetUri: sums ?? sumsUri,
  );

  UpdateInstallerService service(
    MockClient client, {
    Duration downloadTimeout = const Duration(seconds: 5),
    int maximumInstallerBytes = 64 * 1024 * 1024,
  }) {
    final built = UpdateInstallerService(
      clientFactory: () => client,
      downloadTimeout: downloadTimeout,
      maximumInstallerBytes: maximumInstallerBytes,
      temporaryDirectory: temporaryDirectory,
    );
    addTearDown(built.close);
    return built;
  }

  http.Response respondTo(
    http.BaseRequest request, {
    required String sumsBody,
  }) {
    if (request.url.pathSegments.last == 'SHA256SUMS') {
      return http.Response(sumsBody, 200);
    }
    if (request.url.pathSegments.last == installerName) {
      return http.Response.bytes(
        installerBytes,
        200,
        headers: {'content-length': '${installerBytes.length}'},
      );
    }
    return http.Response('not found', 404);
  }

  void forcePlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  Iterable<Directory> leftoverTempDirs() => temporaryDirectory
      .listSync()
      .whereType<Directory>()
      .where((d) => d.path.contains('ownnotes-update-'));

  setUp(() async {
    forcePlatform(TargetPlatform.windows);
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'installer-service-test-',
    );
  });
  tearDown(() => temporaryDirectory.delete(recursive: true));

  test(
    'the install action hands verified bytes to Windows exactly once',
    () async {
      var starts = 0;
      var refuseLaunch = false;
      final updater = UpdateInstallerService(
        clientFactory: () => MockClient(
          (request) async =>
              respondTo(request, sumsBody: '$installerHash  $installerName\n'),
        ),
        bundleDirectory: () => null,
        temporaryDirectory: temporaryDirectory,
        startProcess: (path, args) async {
          starts++;
          expect(await File(path).readAsBytes(), installerBytes);
          if (refuseLaunch) throw const ProcessException('setup', []);
        },
      );
      addTearDown(updater.close);
      Future<UpdateInstallResult> install() => updater.installRelease(
        release(),
        cancellation: DownloadCancellation(),
      );
      expect(await install(), isA<UpdateInstallStarted>());
      expect(starts, 1);
      final before = leftoverTempDirs().map((dir) => dir.path).toSet();
      refuseLaunch = true;
      expect(await install(), isA<UpdateInstallStartFailed>());
      expect(starts, 2);
      expect(leftoverTempDirs().map((dir) => dir.path).toSet(), before);
    },
  );

  test('a good download is verified and offered to install', () async {
    final before = leftoverTempDirs().toList();
    final progress = <int>[];
    final dialogCancellation = DownloadCancellation();
    final result =
        await service(
          MockClient(
            (request) async => respondTo(
              request,
              sumsBody: '$installerHash  $installerName\n',
            ),
          ),
        ).downloadAndVerify(
          release: release(),
          cancellation: dialogCancellation,
          onProgress: (received, total) => progress.add(received),
        );

    expect(result, isA<UpdateInstallReady>());
    expect(dialogCancellation.isCancelled, isFalse);
    final ready = result as UpdateInstallReady;
    expect(await ready.installerFile.readAsBytes(), installerBytes);
    expect(progress, isNotEmpty);
    expect(progress.last, installerBytes.length);

    addTearDown(() {
      final leftover = leftoverTempDirs().where(
        (d) => !before.map((b) => b.path).contains(d.path),
      );
      for (final dir in leftover) {
        dir.deleteSync(recursive: true);
      }
    });
  });

  test('a checksum mismatch is refused and the download is deleted', () async {
    final before = leftoverTempDirs().map((d) => d.path).toSet();
    final result = await service(
      MockClient(
        (request) async => respondTo(
          request,
          // 64 hex characters that are simply not this file's hash.
          sumsBody: '${'0' * 64}  $installerName\n',
        ),
      ),
    ).downloadAndVerify(release: release());

    expect(result, isA<UpdateInstallVerificationFailed>());
    final after = leftoverTempDirs().map((d) => d.path).toSet();
    expect(
      after.difference(before),
      isEmpty,
      reason: 'the mismatched download must not be left behind',
    );
  });

  test('a disk failure ends a download while its body is still open', () async {
    final body = StreamController<List<int>>()..add(installerBytes);
    final firstTerminalEvent = Completer<Object>();
    final uncaught = <Object>[];
    final zone = Zone.current.fork(
      specification: ZoneSpecification(
        handleUncaughtError: (_, _, _, error, _) {
          uncaught.add(error);
          if (!firstTerminalEvent.isCompleted) {
            firstTerminalEvent.complete(error);
          }
        },
      ),
    );
    var firstDownload = true;
    final updater = service(
      MockClient.streaming((request, _) async {
        if (request.url == sumsUri) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('$installerHash  $installerName\n')),
            200,
          );
        }
        expect(request.url, installerUri);
        if (firstDownload) {
          firstDownload = false;
          final destination = leftoverTempDirs().single;
          // A directory at the file path makes the real disk open fail.
          await Directory(
            '${destination.path}${Platform.pathSeparator}$installerName',
          ).create();
          return http.StreamedResponse(body.stream, 200);
        }
        return http.StreamedResponse(Stream.value(installerBytes), 200);
      }),
    );
    final operation = zone.run(
      () => updater.downloadAndVerify(release: release()),
    );
    unawaited(
      operation.then((result) {
        if (!firstTerminalEvent.isCompleted) {
          firstTerminalEvent.complete(result);
        }
      }),
    );
    Object outcome;
    try {
      outcome = await firstTerminalEvent.future.timeout(
        const Duration(seconds: 3),
      );
      expect(body.isClosed, isFalse);
    } finally {
      unawaited(body.close());
      await operation;
    }
    expect(uncaught, isEmpty);
    expect(outcome, isA<UpdateInstallUnavailable>());
    expect(leftoverTempDirs(), isEmpty);

    final retry = await updater.downloadAndVerify(release: release());
    expect(retry, isA<UpdateInstallReady>());
    expect(
      await (retry as UpdateInstallReady).installerFile.readAsBytes(),
      installerBytes,
    );
  });

  test('a SHA256SUMS that does not list the installer is refused', () async {
    final before = leftoverTempDirs().map((d) => d.path).toSet();
    final result = await service(
      MockClient(
        (request) async =>
            respondTo(request, sumsBody: '${'a' * 64}  some-other-file.exe\n'),
      ),
    ).downloadAndVerify(release: release());

    expect(result, isA<UpdateInstallVerificationFailed>());
    final after = leftoverTempDirs().map((d) => d.path).toSet();
    expect(after.difference(before), isEmpty);
  });

  test(
    'a non-GitHub asset host is refused before any request is sent',
    () async {
      final result =
          await service(
            MockClient((request) async {
              fail('must never contact ${request.url}');
            }),
          ).downloadAndVerify(
            release: release(
              installer: Uri.parse('https://malicious.invalid/x.exe'),
            ),
          );

      expect(result, isA<UpdateInstallUnavailable>());
    },
  );

  test('cancelling mid-download refuses and deletes what arrived', () async {
    final before = leftoverTempDirs().map((d) => d.path).toSet();
    final stalled = Completer<http.Response>();
    addTearDown(() {
      if (!stalled.isCompleted) {
        stalled.complete(http.Response.bytes(installerBytes, 200));
      }
    });
    final cancellation = DownloadCancellation();

    final future = service(
      MockClient((request) async {
        if (request.url.pathSegments.last == 'SHA256SUMS') {
          return http.Response('$installerHash  $installerName\n', 200);
        }
        return stalled.future;
      }),
    ).downloadAndVerify(release: release(), cancellation: cancellation);

    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    stalled.complete(
      http.Response.bytes(
        installerBytes,
        200,
        headers: {'content-length': '${installerBytes.length}'},
      ),
    );

    final result = await future;
    expect(result, isA<UpdateInstallCancelled>());
    final after = leftoverTempDirs().map((d) => d.path).toSet();
    expect(after.difference(before), isEmpty);
  });

  test('the phones never download, even with a valid file published', () async {
    for (final platform in const [TargetPlatform.android, TargetPlatform.iOS]) {
      forcePlatform(platform);
      final asked = <Uri>[];
      final result = await service(
        MockClient((request) async {
          asked.add(request.url);
          return http.Response('should not have been asked', 500);
        }),
      ).downloadAndVerify(release: release());

      expect(
        result,
        isA<UpdateInstallUnavailable>(),
        reason: '$platform must not download anything',
      );
      expect(
        asked,
        isEmpty,
        reason: '$platform must not even reach the network',
      );
    }
  });

  test(
    'every desktop does download, and verifies before handing it over',
    () async {
      for (final platform in const [
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      ]) {
        forcePlatform(platform);
        final result = await service(
          MockClient(
            (request) async => respondTo(
              request,
              sumsBody: '$installerHash  $installerName\n',
            ),
          ),
        ).downloadAndVerify(release: release());

        expect(result, isA<UpdateInstallReady>(), reason: '$platform');
        final ready = result as UpdateInstallReady;
        addTearDown(() => ready.installerFile.parent.delete(recursive: true));
        expect(await ready.installerFile.exists(), isTrue, reason: '$platform');
      }
    },
  );

  test(
    'only the registered OwnNotes installation receives silent setup',
    () async {
      final portable = await Directory(
        '${temporaryDirectory.path}/Portable',
      ).create();
      for (final name in ['unins000.dat', 'unins000.exe', 'private.txt']) {
        await File('${portable.path}/$name').create();
      }
      String? location;
      var stopped = false;
      List<String>? args;
      final updater = UpdateInstallerService(
        bundleDirectory: () => portable,
        windowsInstallLocation: () async => location,
        startProcess: (_, arguments) async {
          args = arguments;
        },
        quit: () {
          stopped = true;
        },
        exitDelay: Duration.zero,
      );
      final ready = UpdateInstallReady(
        File('${temporaryDirectory.path}/setup.exe'),
      );
      for (final other in [
        null,
        '${temporaryDirectory.path}/Another application',
      ]) {
        location = other;
        expect(await updater.runInstaller(ready), isTrue);
        expect(args, isEmpty);
        await Future<void>.delayed(Duration.zero);
        expect(stopped, isFalse);
      }
      location = portable.absolute.path;
      expect(await updater.runInstaller(ready), isTrue);
      expect(
        args,
        containsAll(['/VERYSILENT', '/AUTORESTART=1', '/DIR=${portable.path}']),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stopped, isTrue);
      expect(await File('${portable.path}/private.txt').exists(), isTrue);
    },
  );

  test(
    'macOS passes the chosen build to Sparkle and reports failures',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      forcePlatform(TargetPlatform.macOS);
      const channel = MethodChannel('com.nkshub.nextcloudnotes/updater');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var reject = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'install');
        expect(call.arguments, {'build': 63});
        if (reject) throw PlatformException(code: 'update-failed');
        return 'cancelled';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final updater = UpdateInstallerService();
      expect(
        await updater.installMacOSUpdate(63),
        isA<UpdateInstallCancelled>(),
      );
      reject = true;
      expect(
        await updater.installMacOSUpdate(63),
        isA<UpdateInstallStartFailed>(),
      );
      expect(
        await updater.runInstaller(UpdateInstallReady(File('unused.zip'))),
        isFalse,
      );
    },
  );

  test('starting a file that is not a real installer fails cleanly', () async {
    // Windows is the platform that runs the download rather than unpacking it,
    // and without saying so a test process passes this as an Android build,
    // which installs nothing and would prove nothing.
    forcePlatform(TargetPlatform.windows);
    final dir = await Directory.systemTemp.createTemp('ownnotes-update-test-');
    addTearDown(() => dir.delete(recursive: true));
    final bogus = File('${dir.path}${Platform.pathSeparator}bogus.exe');
    await bogus.writeAsBytes(installerBytes);

    final started = await service(
      MockClient((request) async => fail('must never contact ${request.url}')),
    ).runInstaller(UpdateInstallReady(bogus));

    expect(started, isFalse);
  });
}
