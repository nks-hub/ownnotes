import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nextcloudnotes/features/updates/update_check_service.dart';

void main() {
  const tag = 'v0.3.2+13';
  const link = 'https://github.com/nks-hub/ownnotes/releases';
  const assets = {
    TargetPlatform.windows: 'OwnNotes-0.3.2-13-windows-x64-setup.exe',
    TargetPlatform.macOS: 'OwnNotes-0.3.2-13-macOS-universal.zip',
    TargetPlatform.linux: 'ownnotes-linux-x64-0.3.2-13.tar.gz',
  };
  Future<UpdateCheckResult> check(
    TargetPlatform platform, {
    String build = '12',
    String page = '$link/tag/v0.3.2%2B13',
    String download = '$link/download/v0.3.2%2B13',
    int status = 200,
  }) async {
    final client = MockClient((request) async {
      expect(request.url, defaultLatestReleaseUri);
      expect(request.followRedirects, isFalse);
      expect(request.headers['Authorization'], isNull);
      return http.Response(
        jsonEncode({
          'tag_name': tag,
          'html_url': page,
          'assets': [
            for (final name in ['SHA256SUMS', ...assets.values])
              {'name': name, 'browser_download_url': '$download/$name'},
          ],
        }),
        status,
        headers: {'Retry-After': '180'},
      );
    });
    final service = UpdateCheckService(
      currentBuild: build,
      client: client,
      assetPlatform: platform,
    );
    try {
      return await service.check();
    } finally {
      service.close();
    }
  }

  for (final entry in assets.entries) {
    test(
      'matches the published ${entry.key.name} artifact and checksum',
      () async {
        final result = await check(entry.key) as UpdateAvailable;
        expect(result.installerAssetUri!.pathSegments.last, entry.value);
        expect(result.sha256SumsAssetUri!.pathSegments.last, 'SHA256SUMS');
        expect(result.buildNumber, 13);
      },
    );
  }
  test('mobile builds do not select a desktop installer', () async {
    final result = await check(TargetPlatform.android) as UpdateAvailable;
    expect(result.installerAssetUri, isNull);
  });
  test('a current or later build does not offer a downgrade', () async {
    for (final build in ['13', '14']) {
      expect(
        await check(TargetPlatform.linux, build: build),
        isA<UpdateUpToDate>(),
      );
    }
  });
  test('refuses an unrelated repository or cross-release download', () async {
    expect(
      await check(
        TargetPlatform.windows,
        page: 'https://github.com/other/repo/releases/tag/$tag',
      ),
      isA<UpdateCheckUnavailable>(),
    );
    final available =
        await check(
              TargetPlatform.windows,
              download: '$link/download/v0.3.1%2B12',
            )
            as UpdateAvailable;
    expect(available.installerAssetUri, isNull);
    expect(available.sha256SumsAssetUri, isNull);
  });
  test('respects the server retry interval', () async {
    final failure =
        await check(TargetPlatform.linux, status: 429)
            as UpdateCheckUnavailable;
    expect(failure.retryAfter, const Duration(minutes: 3));
  });
}
