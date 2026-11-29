#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 output.tar.gz" >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
bundle="$root/apps/mobile/build/linux/x64/release/bundle"
output="$(realpath -m "$1")"
for asset in ownnotes data/icudtl.dat data/flutter_assets/assets/brand/play-store-icon.png \
  share/icons/hicolor/512x512/apps/com.nkshub.nextcloudnotes.png lib/libapp.so lib/libflutter_linux_gtk.so; do
  test -s "$bundle/$asset" || { echo "Missing bundle file: $asset" >&2; exit 1; }
done
test -x "$bundle/ownnotes"
test -x "$bundle/lib/crashpad_handler"
LC_ALL=C readelf -h "$bundle/ownnotes" | grep 'Machine:.*X86-64' >/dev/null
mkdir -p "$(dirname "$output")"
partial="$(mktemp "$output.XXXXXX")"
trap 'unlink "$partial" 2>/dev/null || true' EXIT
tar -czf "$partial" --transform='flags=r;s,^\.,ownnotes,' -C "$bundle" .
chmod 644 "$partial"
mv -f "$partial" "$output"
sha256sum "$output"
