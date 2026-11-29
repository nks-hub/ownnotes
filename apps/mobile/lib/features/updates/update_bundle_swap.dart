import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Directory runningBundleDirectory() => File(Platform.resolvedExecutable).parent;

const _uninstallKey =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\'
    r'{360923C3-73EB-4CAD-A0B3-745FB22F741D}_is1';

Future<String?> registeredWindowsInstallLocation() async {
  if (!Platform.isWindows) return null;
  final systemRoot = Platform.environment['SystemRoot'];
  if (systemRoot == null) return null;
  final result = await Process.run('$systemRoot/System32/reg.exe', [
    'query',
    _uninstallKey,
    '/v',
    'InstallLocation',
    '/reg:64',
  ]);
  if (result.exitCode != 0) return null;
  return RegExp(
    r'^\s*InstallLocation\s+REG_SZ\s+(.+?)\s*$',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(result.stdout as String)?.group(1);
}

/// A different Inno application can also have an unins000.dat and .exe.
Future<bool> isOwnNotesWindowsInstallation(
  Directory directory,
  String? location,
) async {
  if (location == null) return false;
  String normalize(String path) => path
      .replaceAll('/', '\\')
      .replaceFirst(RegExp(r'\\+$'), '')
      .toLowerCase();
  if (normalize(directory.absolute.path) != normalize(location)) return false;
  await for (final entry in directory.list(followLinks: false)) {
    if (entry is! File) continue;
    final name = entry.uri.pathSegments.last;
    if (RegExp(r'^unins[0-9]{3}\.dat$', caseSensitive: false).hasMatch(name) &&
        await File(
          '${entry.path.substring(0, entry.path.length - 4)}.exe',
        ).exists()) {
      return true;
    }
  }
  return false;
}

/// Only a pristine, packaged directory may be removed after replacement.
Future<bool> isOwnNotesLinuxBundle(Directory root) async {
  if (await FileSystemEntity.type(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return false;
  }
  const manifestName = '.ownnotes-package.json';
  final manifest = File('${root.path}/$manifestName');
  if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await manifest.length() > 256 * 1024) {
    return false;
  }
  final inventory = jsonDecode(await manifest.readAsString());
  if (inventory is! Map<String, dynamic> ||
      ![
        'ownnotes',
        'lib/libapp.so',
        'lib/libflutter_linux_gtk.so',
        'data/icudtl.dat',
        'share/icons/hicolor/512x512/apps/com.nkshub.nextcloudnotes.png',
      ].every(inventory.containsKey)) {
    return false;
  }
  if ((await File('${root.path}/ownnotes').stat()).mode & 0x49 == 0) {
    return false;
  }
  var count = 0;
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    final name = entry.path.substring(root.path.length + 1);
    if (name == manifestName) continue;
    if (!inventory.containsKey(name)) return false;
    if (entry is Directory && inventory[name] == null) {
      count++;
    } else if (entry is File &&
        inventory[name] is String &&
        (await sha256.bind(entry.openRead()).first).toString() ==
            inventory[name]) {
      count++;
    } else {
      return false;
    }
  }
  return count == inventory.length;
}

/// All paths are process arguments. No path is interpreted as shell code.
const linuxBundleSwapScript = r'''
set -u
old_pid=$1
current=$2
replacement=$3
stage=$4
parent=$(dirname -- "$current") || exit 1
[ "$(dirname -- "$stage")" = "$parent" ] || exit 1
case "$(basename -- "$stage")" in .ownnotes-update-*) ;; *) exit 1 ;; esac
[ "$replacement" = "$stage/ownnotes" ] && [ -x "$replacement/ownnotes" ] || exit 1
backup="$stage/previous"
exec 9< "$parent" || exit 1
flock -n 9 || exit 1
command -v python3 >/dev/null || exit 1
: > "$stage/ready" || exit 1
tries=120
while kill -0 "$old_pid" 2>/dev/null; do
  [ "$tries" -gt 0 ] || exit 1
  tries=$((tries - 1))
  sleep 0.5
done
unlink -- "$stage/ready" || exit 1
[ ! -e "$backup" ] || exit 1
mv -T -- "$current" "$backup" || exit 1
if ! mv -T -- "$replacement" "$current"; then
  mv -T -- "$backup" "$current"
  exit 1
fi
"$current/ownnotes" 9<&- &
launched=$!
sleep 1
if ! kill -0 "$launched" 2>/dev/null && ! wait "$launched"; then
  mv -T -- "$current" "$replacement" && mv -T -- "$backup" "$current" || exit 1
  "$current/ownnotes" 9<&- &
  exit 1
fi
# Delete only unchanged package entries; retain any file added during restart.
python3 - "$backup" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
manifest = root / ".ownnotes-package.json"
entries = json.loads(manifest.read_text())
for name in sorted(entries, key=lambda n: n.count("/"), reverse=True):
    path = root / name
    if Path(name).is_absolute() or ".." in Path(name).parts:
        sys.exit(1)
    if any(p.is_symlink() for p in [path, *path.parents] if p != root.parent):
        continue
    if entries[name] is None:
        try:
            path.rmdir()
        except OSError:
            pass
    elif path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == entries[name]:
        path.unlink()
if set(root.iterdir()) == {manifest}:
    manifest.unlink()
    root.rmdir()
PY
rmdir -- "$stage" 2>/dev/null || true
''';
