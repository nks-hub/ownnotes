import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'update_bundle_swap.dart';
import 'update_check_service.dart';

/// Whether this platform may download and install an update itself.
///
/// Windows runs the release installer, Linux swaps its bundle, and macOS uses
/// Sparkle's installer service to cross the App Sandbox boundary.
/// Store builds on phones are updated by their store.
bool get canDownloadAndInstallUpdate {
  if (kIsWeb) {
    return false;
  }
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };
}

/// What installing means here: run the file, or put a directory in place of
/// the running one.
enum UpdateInstallKind { runInstaller, replaceBundle }

/// What the release archives unpack to, and what runs inside them. Checked
/// after unpacking, so an archive that is not shaped like ours is refused
/// before anything is put in the running build's place.
const _linuxBundleName = 'ownnotes';

/// Names the directory an update is unpacked into, beside the build it
/// replaces. Recognisable on sight so a leftover can be cleared, and hidden so
/// it does not appear in a file manager while it exists.
const _stagingPrefix = '.ownnotes-update-';

UpdateInstallKind? _installKind(TargetPlatform platform) => switch (platform) {
  TargetPlatform.windows => UpdateInstallKind.runInstaller,
  TargetPlatform.linux => UpdateInstallKind.replaceBundle,
  _ => null,
};

/// Hosts a real GitHub release asset may live on. `browser_download_url`
/// always starts on `github.com`, which then answers with a redirect to the
/// asset storage host — refusing every redirect outright would make it
/// impossible to ever download the real file, so redirects are allowed only
/// onto hosts GitHub itself controls.
bool _isGitHubControlledHost(Uri uri) {
  if (uri.scheme != 'https') {
    return false;
  }
  if (uri.userInfo.isNotEmpty || uri.port != 443) return false;
  final host = uri.host;
  return host == 'github.com' ||
      host == 'api.github.com' ||
      host.endsWith('.githubusercontent.com');
}

void _exitProcess() => exit(0);

/// Aborts the current HTTP request, including stalled headers or body reads.
final class DownloadCancellation {
  final Completer<void> _abort = Completer<void>();
  bool _cancelled = false;
  bool get isCancelled => _cancelled;

  Future<void> get _abortTrigger => _abort.future;

  void cancel() {
    _cancelled = true;
    _abortRequests();
  }

  void _abortRequests() {
    if (!_abort.isCompleted) _abort.complete();
  }

  void _check() {
    if (_abort.isCompleted) throw const _Cancelled();
  }
}

final class _Cancelled implements Exception {
  const _Cancelled();
}

/// What [UpdateInstallerService.downloadAndVerify] found.
sealed class UpdateInstallResult {
  const UpdateInstallResult();
}

/// Downloaded and its `SHA256SUMS` entry matched — safe to run.
final class UpdateInstallReady extends UpdateInstallResult {
  const UpdateInstallReady(this.installerFile);

  final File installerFile;
}

/// Either the bytes did not hash to the value `SHA256SUMS` published for this
/// file, or that file was never listed there at all. Both mean the same
/// thing: this is not a download to trust, so nothing downloaded survives
/// this result — [UpdateInstallerService] deletes it before returning.
final class UpdateInstallVerificationFailed extends UpdateInstallResult {
  const UpdateInstallVerificationFailed();
}

/// The person cancelled while it was in flight.
final class UpdateInstallCancelled extends UpdateInstallResult {
  const UpdateInstallCancelled();
}

/// GitHub could not be asked, the asset list was missing what this needs, or
/// the download failed outright. Blunt on purpose, same reasoning as
/// [UpdateCheckUnavailable].
final class UpdateInstallUnavailable extends UpdateInstallResult {
  const UpdateInstallUnavailable();
}

final class UpdateInstallStartFailed extends UpdateInstallResult {
  const UpdateInstallStartFailed();
}

final class UpdateInstallStarted extends UpdateInstallResult {
  const UpdateInstallStarted();
}

Future<void> _runInstallerProcess(
  String executable,
  List<String> arguments,
) async {
  await Process.start(executable, arguments, mode: ProcessStartMode.detached);
}

/// Verifies a release against `SHA256SUMS` before installing it on request.
///
/// Every network hop is bounded the same way [UpdateCheckService] bounds its
/// own request: a deadline, a byte ceiling, and a host allow-list a redirect
/// may never leave.
final class UpdateInstallerService {
  UpdateInstallerService({
    http.Client Function()? clientFactory,
    this.downloadTimeout = const Duration(minutes: 5),
    this.maximumInstallerBytes = 128 * 1024 * 1024,
    this.maximumSha256SumsBytes = 16 * 1024,
    this.temporaryDirectory,
    this.exitDelay = const Duration(seconds: 2),
    void Function()? quit,
    Future<void> Function(String executable, List<String> arguments)?
    startProcess,
    this.bundleDirectory = runningBundleDirectory,
    this.windowsInstallLocation = registeredWindowsInstallLocation,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       quit = quit ?? _exitProcess,
       _startProcess = startProcess ?? _runInstallerProcess;

  final http.Client Function() _clientFactory;
  final Future<void> Function(String executable, List<String> arguments)
  _startProcess;
  final Duration downloadTimeout;
  final int maximumInstallerBytes;
  final int maximumSha256SumsBytes;
  final Directory? temporaryDirectory;

  /// How long the window stays up after the swap script is started, so the
  /// person sees that the update began rather than the app simply vanishing.
  final Duration exitDelay;

  /// Ends this process so the waiting script can replace it. Injected, because
  /// a test must be able to watch this being asked for without dying itself.
  final void Function() quit;

  /// Where the running build lives. Injected for the same reason: a test needs
  /// a stand-in installation it may safely have replaced.
  final Directory? Function() bundleDirectory;
  final Future<String?> Function() windowsInstallLocation;
  final Map<DownloadCancellation, http.Client> _downloads = {};

  static const _maxRedirects = 5;
  static final _sha256SumsLine = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$');

  void close() {
    for (final download in _downloads.entries) {
      download.key.cancel();
      download.value.close();
    }
  }

  /// Downloads the installer [release] points at, fetches the release's
  /// `SHA256SUMS`, and refuses to hand back a file whose hash does not match
  /// the line published for it.
  Future<UpdateInstallResult> downloadAndVerify({
    required UpdateAvailable release,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
    DownloadCancellation? cancellation,
  }) async {
    final installerUri = release.installerAssetUri;
    final sumsUri = release.sha256SumsAssetUri;
    if (!canDownloadAndInstallUpdate ||
        installerUri == null ||
        sumsUri == null ||
        !_isGitHubControlledHost(installerUri) ||
        !_isGitHubControlledHost(sumsUri)) {
      return const UpdateInstallUnavailable();
    }
    final cancel = cancellation ?? DownloadCancellation();
    final parts = installerUri.pathSegments;
    if (installerUri.authority != 'github.com' ||
        installerUri.hasFragment ||
        installerUri.hasQuery ||
        parts.length != 6 ||
        !listEquals(parts.take(4).toList(), const [
          'nks-hub',
          'ownnotes',
          'releases',
          'download',
        ]) ||
        sumsUri != installerUri.resolve('SHA256SUMS')) {
      return const UpdateInstallUnavailable();
    }
    final fileName = parts.last;
    if (!RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(fileName) ||
        fileName == '.' ||
        fileName == '..') {
      return const UpdateInstallUnavailable();
    }
    var timedOut = false;
    final client = _clientFactory();
    _downloads[cancel] = client;
    // AbortableRequest registers only after openUrl. Close this operation's
    // HTTP connections too; the cancellation race below bounds pending TLS.
    unawaited(cancel._abortTrigger.then((_) => client.close()));
    final deadline = Timer(downloadTimeout, () {
      timedOut = true;
      cancel._abortRequests();
    });
    try {
      cancel._check();
      return await _downloadAndVerify(
        client: client,
        installerUri: installerUri,
        sumsUri: sumsUri,
        fileName: fileName,
        onProgress: onProgress,
        cancellation: cancel,
      );
    } on Object {
      if (cancel.isCancelled && !timedOut) {
        return const UpdateInstallCancelled();
      }
      return const UpdateInstallUnavailable();
    } finally {
      deadline.cancel();
      _downloads.remove(cancel);
      cancel._abortRequests();
      client.close();
    }
  }

  /// Runs the complete install operation requested by the dialog.
  Future<UpdateInstallResult> installRelease(
    UpdateAvailable release, {
    required DownloadCancellation cancellation,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    if (cancellation.isCancelled) return const UpdateInstallCancelled();
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return installMacOSUpdate(release.buildNumber);
    }
    final result = await downloadAndVerify(
      release: release,
      cancellation: cancellation,
      onProgress: onProgress,
    );
    if (result is! UpdateInstallReady) return result;
    if (cancellation.isCancelled) {
      await _deleteQuietlyWithParent(result.installerFile);
      return const UpdateInstallCancelled();
    }
    if (await runInstaller(result)) return const UpdateInstallStarted();
    await _deleteQuietlyWithParent(result.installerFile);
    return const UpdateInstallStartFailed();
  }

  /// Sparkle owns the macOS download, signature verification, installation and restart.
  Future<UpdateInstallResult> installMacOSUpdate(int buildNumber) async {
    try {
      final result = await const MethodChannel(
        'com.nkshub.nextcloudnotes/updater',
      ).invokeMethod<String>('install', {'build': buildNumber});
      return result == 'cancelled'
          ? const UpdateInstallCancelled()
          : const UpdateInstallStartFailed();
    } on PlatformException {
      return const UpdateInstallStartFailed();
    } on MissingPluginException {
      return const UpdateInstallStartFailed();
    }
  }

  /// Installs a verified Windows or Linux download.
  Future<bool> runInstaller(UpdateInstallReady ready) async {
    return switch (_installKind(defaultTargetPlatform)) {
      UpdateInstallKind.runInstaller => _startInstaller(ready.installerFile),
      UpdateInstallKind.replaceBundle => _replaceRunningBundle(
        ready.installerFile,
      ),
      null => false,
    };
  }

  Future<bool> _startInstaller(File installer) async {
    try {
      final directory = bundleDirectory();
      final installed =
          directory != null &&
          await isOwnNotesWindowsInstallation(
            directory,
            await windowsInstallLocation(),
          );
      final args = installed
          ? [
              '/VERYSILENT',
              '/SUPPRESSMSGBOXES',
              '/NORESTART',
              '/AUTORESTART=1',
              '/DIR=${directory.path}',
            ]
          : const <String>[];
      await _startProcess(installer.path, args);
      if (installed) Timer(exitDelay, quit);
      return true;
    } on Object {
      return false;
    }
  }

  /// Unpacks [archive] next to the running build and hands the swap to a
  /// script that waits for this process to exit.
  ///
  /// The staging directory is a sibling of the build being replaced, not
  /// somewhere under the system temp directory: the script replaces by
  /// renaming, and a rename only stays atomic within one filesystem. A staging
  /// directory on another disk would turn the one irreversible moment into a
  /// long copy that can fail halfway.
  Future<bool> _replaceRunningBundle(File archive) async {
    Directory? staging;
    try {
      final current = bundleDirectory();
      if (current == null || !await isOwnNotesLinuxBundle(current)) {
        return false;
      }
      staging = await current.parent.createTemp(_stagingPrefix);
      final unpacked = await _unpack(archive, staging);
      if (unpacked == null) {
        await _deleteQuietly(staging);
        return false;
      }
      await _startProcess('/bin/sh', [
        '-c',
        linuxBundleSwapScript,
        'ownnotes-update',
        '$pid',
        current.path,
        unpacked.path,
        staging.path,
      ]);
      final ready = File(_join(staging.path, 'ready'));
      for (var attempt = 0; attempt < 60 && !await ready.exists(); attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (!await ready.exists()) {
        await _deleteQuietly(staging);
        return false;
      }
      // The script is already waiting on this process. Leave long enough for
      // the caller to show that the update started, then go.
      Timer(exitDelay, quit);
      return true;
    } on Object {
      if (staging != null) {
        await _deleteQuietly(staging);
      }
      return false;
    }
  }

  Future<Directory?> _unpack(File archive, Directory staging) async {
    final contents = await Process.run(
      '/usr/bin/tar',
      [
        '--list',
        '--verbose',
        '--numeric-owner',
        '--quoting-style=escape',
        '-zf',
        archive.path,
      ],
      environment: {'LC_ALL': 'C'},
    );
    if (contents.exitCode != 0) return null;
    final line = RegExp(
      r'^([d-])\S*\s+[0-9]+/[0-9]+\s+(\d+)\s+\S+\s+\S+\s+(ownnotes(?:/[A-Za-z0-9._/+ -]*)?)$',
    );
    var size = 0;
    final lines = const LineSplitter().convert(contents.stdout as String);
    if (lines.isEmpty || lines.length > 10000) return null;
    for (final entry in lines) {
      final match = line.firstMatch(entry);
      if (match == null || match[3]!.split('/').contains('..')) return null;
      size += int.parse(match[2]!);
      if (size > maximumInstallerBytes * 8) return null;
    }
    final result = await Process.run('/usr/bin/tar', <String>[
      '--no-same-owner',
      '--no-same-permissions',
      '-xzf',
      archive.path,
      '-C',
      staging.path,
    ]);
    if (result.exitCode != 0) return null;
    final root = Directory(_join(staging.path, _linuxBundleName));
    return await isOwnNotesLinuxBundle(root) ? root : null;
  }

  Future<void> _deleteQuietly(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on Object {
      // Best effort, exactly as for a refused download.
    }
  }

  String _join(String first, String second, [String? third, String? fourth]) {
    return <String?>[
      first,
      second,
      third,
      fourth,
    ].whereType<String>().join(Platform.pathSeparator);
  }

  Future<UpdateInstallResult> _downloadAndVerify({
    required http.Client client,
    required Uri installerUri,
    required Uri sumsUri,
    required String fileName,
    required void Function(int receivedBytes, int? totalBytes)? onProgress,
    required DownloadCancellation cancellation,
  }) async {
    final expectedHash = await _expectedHash(
      client,
      sumsUri,
      fileName,
      cancellation,
    );
    cancellation._check();
    if (expectedHash == null) {
      return const UpdateInstallVerificationFailed();
    }
    final download = await _downloadToTemp(
      client,
      installerUri,
      fileName: fileName,
      onProgress: onProgress,
      cancellation: cancellation,
    );
    final file = download.file;
    var verified = false;
    try {
      cancellation._check();
      if (download.sha256 != expectedHash) {
        return const UpdateInstallVerificationFailed();
      }
      verified = true;
      return UpdateInstallReady(file);
    } finally {
      if (!verified) await _deleteQuietlyWithParent(file);
    }
  }

  Future<String?> _expectedHash(
    http.Client client,
    Uri sumsUri,
    String fileName,
    DownloadCancellation cancellation,
  ) async {
    final response = await _open(client, sumsUri, cancellation);
    if (response.statusCode != 200) {
      throw const FormatException('SHA256SUMS could not be read.');
    }
    final body = await _readBounded(response, maximumSha256SumsBytes);
    for (final line in const LineSplitter().convert(body)) {
      final match = _sha256SumsLine.firstMatch(line.trim());
      if (match != null && match.group(2) == fileName) {
        return match.group(1)!.toLowerCase();
      }
    }
    return null;
  }

  Future<({File file, String sha256})> _downloadToTemp(
    http.Client client,
    Uri installerUri, {
    required String fileName,
    required void Function(int receivedBytes, int? totalBytes)? onProgress,
    required DownloadCancellation cancellation,
  }) async {
    final dir = await (temporaryDirectory ?? Directory.systemTemp).createTemp(
      'ownnotes-update-',
    );
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    try {
      final response = await _open(client, installerUri, cancellation);
      if (response.statusCode != 200) {
        throw const FormatException('Installer download failed.');
      }
      final totalBytes = response.contentLength;
      if (totalBytes != null && totalBytes > maximumInstallerBytes) {
        throw const FormatException('Installer is larger than expected.');
      }

      final digestOutput = _DigestOutput();
      final digestInput = sha256.startChunkedConversion(digestOutput);
      final output = await file.open(mode: FileMode.write);
      var received = 0;
      try {
        await for (final chunk in response.stream) {
          cancellation._check();
          received += chunk.length;
          if (received > maximumInstallerBytes) {
            throw const FormatException('Installer is larger than expected.');
          }
          await output.writeFrom(chunk);
          cancellation._check();
          digestInput.add(chunk);
          onProgress?.call(received, totalBytes);
        }
        if (totalBytes != null && received != totalBytes) {
          throw const FormatException('Incomplete download.');
        }
        digestInput.close();
      } finally {
        await output.close();
      }
      return (file: file, sha256: digestOutput.value.toString());
    } on Object {
      await _deleteQuietlyWithParent(file);
      rethrow;
    }
  }

  /// Deletes [file] and the temporary directory `_downloadToTemp` made just
  /// for it. Every path that refuses a download — a mismatched hash, a
  /// cancellation, a network failure — routes through here, so nothing
  /// downloaded is ever left behind under `Directory.systemTemp`.
  Future<void> _deleteQuietlyWithParent(File file) async {
    try {
      final parent = file.parent;
      if (await parent.exists()) {
        await parent.delete(recursive: true);
      }
    } on Object {
      // Best effort: a file that failed to download or verify is not worth
      // failing the whole result over failing to clean up too.
    }
  }

  /// Sends [uri], following redirects by hand so every hop — not just the
  /// first request — can be checked against [_isGitHubControlledHost] before
  /// it is trusted.
  Future<http.StreamedResponse> _open(
    http.Client client,
    Uri uri,
    DownloadCancellation cancellation, {
    int redirectsLeft = _maxRedirects,
  }) async {
    cancellation._check();
    final request =
        http.AbortableRequest(
            'GET',
            uri,
            abortTrigger: cancellation._abortTrigger,
          )
          ..headers['User-Agent'] = 'OwnNotes'
          ..followRedirects = false
          ..maxRedirects = 0;
    // IOClient may still be awaiting openUrl when its client is closed.
    // Unblock this await too, so the caller can finish its file cleanup.
    final response = await Future.any<http.StreamedResponse>([
      client.send(request),
      cancellation._abortTrigger.then((_) => throw const _Cancelled()),
    ]);
    cancellation._check();
    if (response.statusCode >= 300 && response.statusCode < 400) {
      final location = response.headers['location'];
      if (location == null || redirectsLeft <= 0) {
        throw const FormatException('Redirect could not be followed.');
      }
      final target = uri.resolveUri(Uri.parse(location));
      if (!_isGitHubControlledHost(target)) {
        throw const FormatException('Redirect left GitHub.');
      }
      return _open(
        client,
        target,
        cancellation,
        redirectsLeft: redirectsLeft - 1,
      );
    }
    return response;
  }

  Future<String> _readBounded(
    http.StreamedResponse response,
    int maximumBytes,
  ) async {
    if ((response.contentLength ?? 0) > maximumBytes) {
      throw const FormatException('The answer is too large to read.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > maximumBytes) {
        throw const FormatException('The answer is too large to read.');
      }
    }
    return utf8.decode(bytes.takeBytes());
  }
}

final class _DigestOutput implements Sink<Digest> {
  Digest? _value;

  Digest get value {
    final digest = _value;
    if (digest == null) {
      throw StateError('SHA-256 conversion did not complete.');
    }
    return digest;
  }

  @override
  void add(Digest data) {
    if (_value != null) {
      throw StateError('SHA-256 conversion emitted more than one digest.');
    }
    _value = data;
  }

  @override
  void close() {}
}
