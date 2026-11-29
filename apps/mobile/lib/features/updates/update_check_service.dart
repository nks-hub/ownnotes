import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

final defaultLatestReleaseUri = Uri.https(
  'api.github.com',
  '/repos/nks-hub/ownnotes/releases/latest',
);

const updateCheckInterval = Duration(minutes: 15);
const updateRetryInterval = Duration(minutes: 2);
final _tagPattern = RegExp(r'^v(\d+\.\d+\.\d+)\+(\d+)$');

String? _installerName(TargetPlatform platform, RegExpMatch tag) {
  final version = '${tag[1]}-${tag[2]}';
  return switch (platform) {
    TargetPlatform.windows => 'OwnNotes-$version-windows-x64-setup.exe',
    TargetPlatform.macOS => 'OwnNotes-$version-macOS-universal.zip',
    TargetPlatform.linux => 'ownnotes-linux-x64-$version.tar.gz',
    _ => null,
  };
}

/// What one check found.
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// Nothing newer is published. Also the answer for a build that is *ahead* of
/// the newest release, which is what a developer running their own build has.
final class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate();
}

/// A newer build exists. [releaseUri] is the release page to open in a
/// browser. [installerAssetUri] and [sha256SumsAssetUri] are set only when the
/// release carries this platform's own download and the checksum list to
/// check it against; without both, the release page is all there is to offer.
@immutable
final class UpdateAvailable extends UpdateCheckResult {
  const UpdateAvailable({
    required this.buildNumber,
    required this.name,
    required this.releaseUri,
    this.installerAssetUri,
    this.sha256SumsAssetUri,
  });

  final int buildNumber;
  final String name;
  final Uri releaseUri;

  /// The Windows installer, the macOS application zip or the Linux tarball,
  /// whichever this platform is.
  final Uri? installerAssetUri;
  final Uri? sha256SumsAssetUri;
}

/// GitHub could not be asked, or answered something this cannot read. A
/// deliberately blunt single case: from the settings screen there is nothing
/// useful to say beyond "ask again later", and the reasons — offline, rate
/// limited, a redirect, a body that is not the release JSON — all lead there.
final class UpdateCheckUnavailable extends UpdateCheckResult {
  const UpdateCheckUnavailable({this.retryAfter});

  final Duration? retryAfter;
}

/// Asks GitHub for the newest published release and compares its build number
/// with this one.
///
/// Everything is bounded: the whole exchange has one deadline, the body is
/// read with a ceiling instead of into memory unseen, and a redirect is never
/// followed — a 3xx would be some other host answering for the release list,
/// so it counts as no answer at all.
final class UpdateCheckService {
  UpdateCheckService({
    http.Client? client,
    Uri? latestReleaseUri,
    required this.currentBuild,
    this.timeout = const Duration(seconds: 10),
    this.maximumResponseBytes = 128 * 1024,
    this.assetPlatform,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _uri = latestReleaseUri ?? defaultLatestReleaseUri,
       _clock = clock ?? DateTime.now;

  final http.Client _client;
  final Uri _uri;
  final DateTime Function() _clock;
  final String currentBuild;
  final Duration timeout;
  final int maximumResponseBytes;

  /// Which platform's asset to look for. Null means this one; a test names
  /// another so every platform's choice can be checked from one machine.
  final TargetPlatform? assetPlatform;

  Future<UpdateCheckResult> check() async {
    final current = int.tryParse(currentBuild.trim());
    if (current == null) {
      return const UpdateCheckUnavailable();
    }
    try {
      return await _ask(current).timeout(timeout);
    } on Object {
      return const UpdateCheckUnavailable();
    }
  }

  void close() => _client.close();

  Future<UpdateCheckResult> _ask(int current) async {
    final request = http.Request('GET', _uri)
      ..headers.addAll(<String, String>{
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        // The REST API refuses a request without one, and naming the app is
        // more honest than hiding behind the default.
        'User-Agent': 'OwnNotes/$currentBuild',
      })
      ..followRedirects = false
      ..maxRedirects = 0;

    final response = await _client.send(request);
    final body = await _readBounded(response);
    if (response.statusCode != 200) {
      return UpdateCheckUnavailable(retryAfter: _retryAfter(response));
    }

    final decoded = jsonDecode(body);
    if (decoded is! Map<String, Object?>) {
      return const UpdateCheckUnavailable();
    }
    final tag = decoded['tag_name'];
    if (tag is! String) {
      return const UpdateCheckUnavailable();
    }
    final match = _tagPattern.firstMatch(tag);
    final published = match == null ? null : int.tryParse(match[2]!);
    if (published == null || match == null) {
      return const UpdateCheckUnavailable();
    }
    if (published <= current) {
      return const UpdateUpToDate();
    }

    final releaseUri = _releaseLink(decoded['html_url'], ['tag', tag]);
    if (releaseUri == null) {
      return const UpdateCheckUnavailable();
    }
    final name = decoded['name'];
    final (installer, sums) = _platformAssets(decoded['assets'], tag, match);
    return UpdateAvailable(
      buildNumber: published,
      name: name is String && name.trim().isNotEmpty ? name.trim() : tag,
      releaseUri: releaseUri,
      installerAssetUri: installer,
      sha256SumsAssetUri: sums,
    );
  }

  Duration? _retryAfter(http.StreamedResponse response) {
    if (response.statusCode != 403 && response.statusCode != 429) return null;
    final headers = response.headers.map(
      (name, value) => MapEntry(name.toLowerCase(), value),
    );
    var seconds = int.tryParse(headers['retry-after'] ?? '');
    if (seconds == null && headers['x-ratelimit-remaining'] == '0') {
      final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
      if (reset != null) {
        seconds = reset - _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
      }
    }
    if (seconds == null || seconds <= 0) return null;
    return Duration(seconds: seconds.clamp(60, 86400));
  }

  /// Picks this platform's download and the release's `SHA256SUMS` list out of
  /// the asset array, if both are there. Every asset URL goes through the same
  /// GitHub-only check as the release page: [UpdateInstallerService] downloads
  /// real bytes from whatever this returns, so a stray asset pointing off
  /// GitHub must never survive this far.
  (Uri?, Uri?) _platformAssets(Object? assets, String tag, RegExpMatch match) {
    if (assets is! List<Object?>) {
      return (null, null);
    }
    final wanted = _installerName(
      assetPlatform ?? defaultTargetPlatform,
      match,
    );
    Uri? installer;
    Uri? sums;
    for (final asset in assets) {
      if (asset is! Map<String, Object?>) {
        continue;
      }
      final name = asset['name'];
      if (name is! String) continue;
      final uri = _releaseLink(asset['browser_download_url'], [
        'download',
        tag,
        name,
      ]);
      if (uri == null) {
        continue;
      }
      if (name == 'SHA256SUMS') {
        sums = uri;
      } else if (name == wanted) {
        installer = uri;
      }
    }
    return (installer, sums);
  }

  Future<String> _readBounded(http.StreamedResponse response) async {
    if ((response.contentLength ?? 0) > maximumResponseBytes) {
      throw const FormatException('The release answer is too large to read.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > maximumResponseBytes) {
        throw const FormatException('The release answer is too large to read.');
      }
    }
    return utf8.decode(bytes.takeBytes());
  }

  Uri? _releaseLink(Object? value, List<String> suffix) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.authority != 'github.com' ||
        uri.hasQuery ||
        uri.hasFragment ||
        !listEquals(uri.pathSegments, [
          'nks-hub',
          'ownnotes',
          'releases',
          ...suffix,
        ])) {
      return null;
    }
    return uri;
  }
}
