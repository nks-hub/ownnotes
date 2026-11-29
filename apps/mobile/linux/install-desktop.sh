#!/usr/bin/env bash
set -euo pipefail
bundle="$(cd "$(dirname "$0")" && pwd)"
python3 - "$bundle" <<'PY'
import os
import shutil
import sys
from pathlib import Path

bundle = Path(sys.argv[1])
app_id = "com.nkshub.nextcloudnotes"
data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
binary = str(bundle / "ownnotes")
if any(ord(c) < 32 for c in binary):
    raise SystemExit("The directory name contains a control character")
# The desktop entry value and its quoted Exec argument each parse backslashes.
quoted = "".join("\\" + c if c in '"\x60$\\' else c for c in binary)
quoted = quoted.replace("\\", "\\\\").replace("%", "%%")
icon = Path("icons/hicolor/512x512/apps") / (app_id + ".png")
(data / icon.parent).mkdir(parents=True, exist_ok=True)
shutil.copyfile(bundle / "share" / icon, data / icon)
entry = Path("applications") / (app_id + ".desktop")
(data / entry.parent).mkdir(parents=True, exist_ok=True)
source = (bundle / "share" / entry).read_text()
(data / entry).write_text(source.replace("Exec=ownnotes\n", f'Exec="{quoted}"\n'))
print(data / entry)
PY
