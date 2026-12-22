#!/bin/zsh
# Verify portable settings without writing to Application Support.
set -eu
cd "${0:A:h:h}"
bin="${1:-$PWD/build/Snapshot.app}/Contents/MacOS/Snapshot"
temp=$(mktemp -d)
trap 'find "$temp" -depth -delete' EXIT
"$bin" --check-config Resources/Defaults.json
"$bin" --export-config > "$temp/effective.json"
"$bin" --check-config "$temp/effective.json"
python3 - "$temp" <<'PY'
import json, sys
from pathlib import Path
work = Path(sys.argv[1])
defaults = json.loads(Path("Resources/Defaults.json").read_text())
actual = json.loads((work / "effective.json").read_text())
assert set(actual) == set(defaults) == {
    "shortcutKey", "initialTool", "penColor", "strokeWidth", "counterRadius",
    "highlighterWidth", "mosaicBlockSize", "textSize", "recordingFPS", "ocrLanguages"
}
(work / "other.json").write_text(json.dumps(dict(defaults, shortcutKey="Z", initialTool="arrow")))
(work / "invalid.json").write_text(json.dumps(dict(defaults, shortcutKey="AA", recordingFPS=-1)))
PY
"$bin" --check-config "$temp/other.json"
if "$bin" --check-config "$temp/invalid.json" > /dev/null; then
    print -u2 'Expected rejection of out-of-range values'
    exit 1
fi
print 'PASS profile export, alternate shortcut and invalid input'
