#!/bin/bash
# Draws the app icon in its two forms.
#
#   Scripts/icon.sh                 draws the standard icon and replaces the
#                                   committed file, Packaging/ACM.icns
#   Scripts/icon.sh --check         draws it and fails unless the committed
#                                   file holds the same bytes; writes nothing
#   Scripts/icon.sh --document DIR  puts the layered icon together as
#                                   DIR/ACM.icon, for actool (Scripts/bundle.sh)
#   Scripts/icon.sh --layers DIR    has the system's tool export the layered
#                                   icon into DIR, default, dark, clear and
#                                   tinted at 256 and 32 pixels, and checks
#                                   what the eight pictures show
#
# A relative DIR is taken from the directory the script is called in. It is
# made if it is not there; nothing in it is removed.
#
# The standard icon: Packaging/icon/render.swift draws the same bytes from
# the same source, so the committed icon can be compared with a fresh one: a
# change to the drawing that was not followed by a run of this script fails
# the check.
#
# The layered icon: of the document only Packaging/icon/icon.json is
# committed; Packaging/icon/layers.swift draws its two pictures from the
# shapes the standard icon has (Packaging/icon/geometry.swift). Nothing that
# is built from it is committed. The exports are what can be seen of it
# without a screen; what the Dock shows is not.
#
# Export DEVELOPER_DIR to choose the Xcode; without it this script takes
# /Applications/Xcode.app.
set -euo pipefail

usage() {
  echo "usage: icon.sh [--check | --document DIR | --layers DIR]" >&2
  exit 64
}

MODE="write"
OUT=""
case "$#:${1:-}" in
  0:) ;;
  1:--check) MODE="check" ;;
  2:--document) MODE="document" ;;
  2:--layers) MODE="layers" ;;
  *) usage ;;
esac
if [ "$#" -eq 2 ]; then
  [ -n "$2" ] || usage
  case "$2" in
    /*) OUT="$2" ;;
    *) OUT="$PWD/$2" ;;
  esac
fi

cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/acm-icon.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

fail() {
  echo "icon.sh: $1" >&2
  exit 1
}

# Puts the layered icon together as $1/ACM.icon. The name is the icon's:
# actool calls what it compiles after the document.
document() {
  swiftc -parse-as-library Packaging/icon/geometry.swift Packaging/icon/layers.swift -o "$WORK/layers"
  mkdir -p "$1"
  [ ! -e "$1/ACM.icon" ] || fail "$1/ACM.icon is there already"
  "$WORK/layers" Packaging/icon/icon.json "$1/ACM.icon"
}

if [ "$MODE" = "document" ]; then
  document "$OUT"
  echo "icon.sh: wrote $OUT/ACM.icon"
  exit 0
fi

if [ "$MODE" = "layers" ]; then
  # Icon Composer's tool, inside the Xcode that is selected.
  ICTOOL="${DEVELOPER_DIR%/Developer}/Applications/Icon Composer.app/Contents/Executables/ictool"
  [ -x "$ICTOOL" ] || fail "no ictool at $ICTOOL"
  document "$WORK"
  mkdir -p "$OUT"
  for rendition in Default Dark ClearLight TintedDark; do
    for pixels in 256 32; do
      "$ICTOOL" "$WORK/ACM.icon" --export-image --output-file "$OUT/$rendition-$pixels.png" \
        --platform macOS --rendition "$rendition" --width "$pixels" --height "$pixels" --scale 1 \
        >"$WORK/ictool.log" 2>&1 || {
        cat "$WORK/ictool.log" >&2
        fail "ictool did not export $rendition at $pixels pixels"
      }
    done
  done
  swift Packaging/icon/exports.swift "$OUT"
  echo "icon.sh: wrote the eight exports into $OUT"
  exit 0
fi

mkdir "$WORK/ACM.iconset"
swiftc -parse-as-library Packaging/icon/geometry.swift Packaging/icon/render.swift -o "$WORK/render"
"$WORK/render" "$WORK/ACM.iconset" "$WORK/ACM.icns"

# render.swift packs the file itself. The system has to read all ten
# pictures back out of it with the pixels that were drawn, through ImageIO
# and through its own tool, or the file is not kept: compare.swift says
# what is compared and why two pictures are judged by ImageIO alone where
# they are partly transparent.
iconutil -c iconset -o "$WORK/read-back.iconset" "$WORK/ACM.icns"
swift Packaging/icon/compare.swift "$WORK/ACM.iconset" "$WORK/ACM.icns" "$WORK/read-back.iconset"

# The committed file has a limit, which is why render.swift encodes it.
LIMIT=300000
SIZE="$(wc -c <"$WORK/ACM.icns" | tr -d ' ')"
if [ "$SIZE" -gt "$LIMIT" ]; then
  echo "icon.sh: the icon is $SIZE bytes, over the limit of $LIMIT" >&2
  exit 1
fi

if [ "$MODE" = "check" ]; then
  if ! cmp -s "$WORK/ACM.icns" Packaging/ACM.icns; then
    echo "icon.sh: Packaging/ACM.icns is not what Packaging/icon/render.swift draws; run Scripts/icon.sh and keep the file it writes" >&2
    exit 1
  fi
  echo "icon.sh: Packaging/ACM.icns is what Packaging/icon/render.swift draws"
  exit 0
fi

# Moved into place whole, so a failed run leaves the committed icon alone.
mv "$WORK/ACM.icns" Packaging/ACM.icns
echo "icon.sh: wrote Packaging/ACM.icns ($(wc -c <Packaging/ACM.icns | tr -d ' ') bytes)"
