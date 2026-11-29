import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextcloudnotes/features/updates/update_installer_service.dart';

void main() {
  Future<void> package(
    Directory root,
    String label, {
    bool fail = false,
  }) async {
    for (final path in [
      'lib/libapp.so',
      'lib/libflutter_linux_gtk.so',
      'data/icudtl.dat',
      'share/icons/hicolor/512x512/apps/com.nkshub.nextcloudnotes.png',
    ]) {
      final file = File('${root.path}/$path');
      await file.create(recursive: true);
      await file.writeAsString(label);
    }
    final binary = File('${root.path}/ownnotes');
    await binary.writeAsString(
      fail
          ? '#!/bin/sh\nexit 42\n'
          : '#!/bin/sh\nprintf %s $label > "\$(dirname "\$0")/../launched"\n',
    );
    expect((await Process.run('chmod', ['755', binary.path])).exitCode, 0);
    final entries = <String, String?>{};
    await for (final entry in root.list(recursive: true)) {
      entries[entry.path.substring(root.path.length + 1)] = entry is File
          ? (await sha256.bind(entry.openRead()).first).toString()
          : null;
    }
    await File(
      '${root.path}/.ownnotes-package.json',
    ).writeAsString(jsonEncode(entries));
  }

  for (final broken in [false, true]) {
    test(
      'Linux replaces the bundle or recovers its predecessor (broken=$broken)',
      () async {
        final base = await Directory.systemTemp.createTemp(
          'ownnotes-install-test-',
        );
        addTearDown(() => base.delete(recursive: true));
        final old = await Directory('${base.path}/OwnNotes directory').create();
        final build = await Directory(
          '${base.path}/build/ownnotes',
        ).create(recursive: true);
        await package(old, 'old');
        await package(build, 'new', fail: broken);
        final archive = File('${base.path}/update.tar.gz');
        expect(
          (await Process.run('/usr/bin/tar', [
            'czf',
            archive.path,
            '-C',
            build.parent.path,
            'ownnotes',
          ])).exitCode,
          0,
        );
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        List<String>? args;
        final updater = UpdateInstallerService(
          bundleDirectory: () => old,
          startProcess: (exe, arguments) async {
            expect(exe, '/bin/sh');
            args = arguments.toList();
            await File('${arguments.last}/ready').create();
          },
          quit: () {},
          exitDelay: Duration.zero,
        );
        final ready = UpdateInstallReady(archive);
        final note = await File('${old.path}/data/personal.note').create();
        expect(await updater.runInstaller(ready), isFalse);
        expect(args, isNull);
        expect(await note.exists(), isTrue);
        await note.delete();
        expect(await updater.runInstaller(ready), isTrue);
        // Replace this live test runner PID with a child that has exited.
        final child = await Process.start('/bin/true', []);
        await child.exitCode;
        args![3] = '${child.pid}';
        final swapped = await Process.run('/bin/sh', args!);
        expect(swapped.exitCode, broken ? 1 : 0, reason: '${swapped.stderr}');
        final marker = File('${base.path}/launched');
        for (var i = 0; i < 20 && !await marker.exists(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(await marker.readAsString(), broken ? 'old' : 'new');
        expect(
          await File('${old.path}/lib/libapp.so').readAsString(),
          broken ? 'old' : 'new',
        );
      },
      skip: !Platform.isLinux,
    );
  }
}
