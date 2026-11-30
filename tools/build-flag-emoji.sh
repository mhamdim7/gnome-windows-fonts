#!/usr/bin/env bash
# Rebuild fonts/FlagEmoji.ttf: the flag emoji of Noto Color Emoji (OFL-1.1)
# and nothing else, renamed to "Flag Emoji". Needs Python 3; fontTools is
# installed into a throwaway virtual environment.
#
# Usage: tools/build-flag-emoji.sh [path/to/Noto-COLRv1.ttf]
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NOTO=${1:-$(fc-match -f '%{file}' 'Noto Color Emoji')}
[[ -f $NOTO ]] || { echo "Noto Color Emoji not found. Pass its .ttf path." >&2; exit 1; }
case $NOTO in *COLRv1*) ;; *) echo "Warning: $NOTO may not be the COLRv1 (vector) build." >&2 ;; esac

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install -q fonttools

# Regional indicator letters U+1F1E6..U+1F1FF; GSUB closure keeps every flag ligature
"$WORK/venv/bin/pyftsubset" "$NOTO" \
  --unicodes='U+1F1E6-1F1FF' --layout-features='*' --glyph-names --notdef-outline \
  --output-file="$WORK/subset.ttf"

"$WORK/venv/bin/python" -I - "$WORK/subset.ttf" "$REPO_DIR/fonts/FlagEmoji.ttf" <<'EOF'
import sys
from fontTools.ttLib import TTFont

src, dst = sys.argv[1], sys.argv[2]
font = TTFont(src)
names = {
    1: "Flag Emoji", 2: "Regular", 4: "Flag Emoji", 6: "FlagEmoji-Regular",
    3: "Flag Emoji (subset of Noto Color Emoji, OFL-1.1)", 16: "Flag Emoji", 17: "Regular",
}
table = font["name"]
table.names = [n for n in table.names if n.nameID not in names]
for name_id, text in names.items():
    table.setName(text, name_id, 3, 1, 0x409)
font.save(dst)

check = TTFont(dst)
ri = sum(1 for cp in check.getBestCmap() if 0x1F1E6 <= cp <= 0x1F1FF)
print(f"Wrote {dst}: {ri} regional indicators, COLR v{check['COLR'].version}")
EOF
