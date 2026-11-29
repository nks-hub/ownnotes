#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 package.tar.gz [screenshot.png]" >&2
  exit 2
fi
archive="$(realpath "$1")"
image=""
if [[ $# -eq 2 ]]; then
  image="$(realpath -m "$2")"
  mkdir -p "$(dirname "$image")"
fi
tool_dir="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'find "$scratch" -depth -delete' EXIT
export XDG_DATA_HOME="$scratch/data" XDG_CONFIG_HOME="$scratch/config"
export XDG_CACHE_HOME="$scratch/cache" XDG_RUNTIME_DIR="$scratch/runtime"
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 LC_ALL=C.UTF-8 LANGUAGE=en
mkdir -p "$XDG_DATA_HOME/applications" "$XDG_CONFIG_HOME" "$scratch/documents"
mkdir -m 700 "$XDG_RUNTIME_DIR"
printf 'XDG_DOCUMENTS_DIR="%s"\n' "$scratch/documents" > "$XDG_CONFIG_HOME/user-dirs.dirs"
tar -xzf "$archive" -C "$scratch"
xvfb-run -a -s '-screen 0 2560x1600x24 +extension GLX' dbus-run-session -- \
  /usr/bin/python3 "$tool_dir/linux_gui_test.py" "$scratch" "$image"
