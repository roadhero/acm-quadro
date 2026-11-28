#!/bin/bash
# Builds ACM in release and wraps it into an ad-hoc signed app bundle.
#
#   SCRATCH       the build directory           (default: .build in the repository)
#   APP           the bundle that is written    (default: .build/ACM.app in the repository)
#   LAYERED_ICON  0 leaves the layered icon out (default: it is compiled in)
#
# A relative SCRATCH or APP is taken from the directory the script is called
# in, not from the repository. APP must end in ".app"; whatever is at that
# path is deleted first.
#
# Before it builds, it checks what goes into the bundle beside the binary:
# the icon is there, and Info.plist names this app, its executable and its
# icon, carries a version, the system the package is built for, the
# principal class and a copyright line. Nothing else reads the plist before
# a person opens the app: the relocation proof runs the binary directly.
#
# The bundle carries the icon twice. Packaging/ACM.icns, which is committed,
# is the standard icon (CFBundleIconFile). The layered icon is compiled here
# by actool from the document Scripts/icon.sh puts together, into
# Assets.car (CFBundleIconName): the system draws it in its default, dark,
# clear and tinted appearances. Without the tools for it the build fails;
# LAYERED_ICON=0 is the one way to a bundle with the standard icon alone.
#
# Export DEVELOPER_DIR to choose the Xcode; this script does not select one.
set -euo pipefail

CALLER="$PWD"
cd "$(dirname "$0")/.."

# The path as the caller means it: absolute as given, relative from where
# the script was called.
from_caller() {
  case "$1" in
    /*) printf '%s' "$1" ;;
    *) printf '%s' "$CALLER/$1" ;;
  esac
}

SCRATCH="${SCRATCH:+$(from_caller "$SCRATCH")}"
SCRATCH="${SCRATCH:-.build}"
if [ -n "${APP+set}" ]; then
  # This path is removed below: an empty one, the root, or anything that is
  # not an app bundle by name is refused.
  APP="${APP%/}"
  case "$APP" in
    *[!/].app) ;;
    *)
      echo "bundle.sh: APP must be a path that ends in a name with .app" >&2
      exit 64
      ;;
  esac
  APP="$(from_caller "$APP")"
else
  APP=".build/ACM.app"
fi

PLIST=Packaging/Info.plist
ICON=ACM

fail() {
  echo "bundle.sh: $1" >&2
  exit 1
}

# The value of a key of Info.plist; empty when the key is missing or is not
# a plain value.
plist_value() {
  plutil -extract "$1" raw -o - "$PLIST" 2>/dev/null || true
}

# Refuses a key that is missing or does not hold `$2`.
require_plist() {
  local value
  value="$(plist_value "$1")"
  [ "$value" = "$2" ] || fail "$PLIST: $1 is \"$value\", expected \"$2\""
}

# Refuses a version that is not three numbers with dots between them.
require_version() {
  local value
  value="$(plist_value "$1")"
  case "$value" in
    *[!0-9.]* | "" | .* | *. | *..*) fail "$PLIST: $1 is \"$value\", expected a version like 0.1.0" ;;
    *.*.*.*) fail "$PLIST: $1 is \"$value\", expected a version like 0.1.0" ;;
    *.*.*) ;;
    *) fail "$PLIST: $1 is \"$value\", expected a version like 0.1.0" ;;
  esac
}

# Refuses an icon file the system's own tool reads no picture out of: an
# empty file, or one that is an icon by its name only.
require_icon() {
  local read_back pictures
  [ -s "$1" ] || fail "$1 is empty; Scripts/icon.sh makes it"
  read_back="$(mktemp -d "${TMPDIR:-/tmp}/acm-bundle-icon.XXXXXX")"
  pictures=""
  if iconutil -c iconset -o "$read_back/read-back.iconset" "$1" >/dev/null 2>&1; then
    pictures="$(find "$read_back/read-back.iconset" -name '*.png' -size +0)"
  fi
  rm -rf -- "$read_back"
  [ -n "$pictures" ] || fail "$1 is not an icon: iconutil reads no picture out of it"
}

# Compiles the layered icon into $1/Assets.car and refuses a result that
# is not what the bundle needs: a catalogue for the three appearances the
# system asks for (tinted covers clear), under the icon's name.
compile_layered_icon() {
  local log listing
  Scripts/icon.sh --document "$1"
  mkdir "$1/compiled"
  log="$1/actool.log"
  if ! xcrun actool "$1/$ICON.icon" --compile "$1/compiled" --app-icon "$ICON" \
    --platform macosx --minimum-deployment-target "$PLATFORM.0" \
    --output-partial-info-plist "$1/compiled/partial.plist" >"$log" 2>&1; then
    cat "$log" >&2
    fail "actool did not compile the layered icon"
  fi
  # Read whole before it is searched, as below.
  listing="$(cat "$log")"
  case "$listing" in
    *warning:* | *error:*)
      cat "$log" >&2
      fail "actool compiled the layered icon with a warning or an error"
      ;;
  esac
  [ -s "$1/compiled/Assets.car" ] || fail "actool wrote no Assets.car"
  [ "$(wc -c <"$1/compiled/Assets.car" | tr -d ' ')" -le 5000000 ] ||
    fail "Assets.car is over 5 MB"
  [ "$(plutil -extract CFBundleIconName raw -o - "$1/compiled/partial.plist" 2>/dev/null || true)" = "$ICON" ] ||
    fail "actool did not name the icon $ICON"
  listing="$(xcrun assetutil --info "$1/compiled/Assets.car")"
  for appearance in NSAppearanceNameAqua NSAppearanceNameDarkAqua ISAppearanceTintable; do
    case "$listing" in
      *"$appearance"*) ;;
      *) fail "Assets.car has no rendition for $appearance" ;;
    esac
  done
}

plutil -lint "$PLIST" >/dev/null || fail "$PLIST is not a property list"
[ -f "Packaging/$ICON.icns" ] || fail "no icon at Packaging/$ICON.icns; Scripts/icon.sh makes it"
require_icon "Packaging/$ICON.icns"
# The system the package is built for: `.macOS(.v26)` in Package.swift.
PLATFORM="$(sed -n 's/.*\.macOS(\.v\([0-9][0-9]*\)).*/\1/p' Package.swift)"
case "$PLATFORM" in
  "" | *[!0-9]*) fail "Package.swift names no one macOS version to compare $PLIST with" ;;
esac
require_plist CFBundleIdentifier io.github.roadhero.acm
require_plist CFBundleExecutable ACM
require_plist CFBundleName ACM
require_plist CFBundlePackageType APPL
require_plist CFBundleIconFile "$ICON"
require_plist CFBundleIconName "$ICON"
require_plist LSMinimumSystemVersion "$PLATFORM.0"
require_plist NSPrincipalClass NSApplication
require_version CFBundleShortVersionString
require_version CFBundleVersion
# A copyright line of spaces alone is none.
COPYRIGHT="$(plist_value NSHumanReadableCopyright | tr -d '[:space:]')"
[ -n "$COPYRIGHT" ] || fail "$PLIST: NSHumanReadableCopyright is missing or blank"

ICON_WORK=""
trap '[ -z "$ICON_WORK" ] || rm -rf -- "$ICON_WORK"' EXIT
if [ "${LAYERED_ICON:-1}" != "0" ]; then
  ICON_WORK="$(mktemp -d "${TMPDIR:-/tmp}/acm-bundle-layers.XXXXXX")"
  compile_layered_icon "$ICON_WORK"
fi

# A plain release build, with cross-module optimisation as SwiftPM turns it
# on.
#
# A warning fails this build as it fails the debug build on CI: the rule is
# zero warnings, and the release build compiles the same sources another
# way.
BUILD=(
  swift build -c release --product ACM --scratch-path "$SCRATCH"
  -Xswiftc -warnings-as-errors
)
"${BUILD[@]}"
BIN="$("${BUILD[@]}" --show-bin-path)"

# The demo reports travel in the package's resource bundle; without it the
# app cannot show its demo device.
RESOURCES="$BIN/QuadroKit_QuadroAppCore.bundle"
[ -x "$BIN/ACM" ] || { echo "bundle.sh: no executable at $BIN/ACM" >&2; exit 1; }
[ -d "$RESOURCES" ] || { echo "bundle.sh: no resource bundle at $RESOURCES" >&2; exit 1; }

rm -rf -- "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ACM" "$APP/Contents/MacOS/"
cp -R "$BIN"/*.bundle "$APP/Contents/Resources/"
cp "Packaging/$ICON.icns" "$APP/Contents/Resources/"
# Only the catalogue: actool also writes a flattened icon of its own, and
# the committed one, whose pixels are checked, is the one that ships.
if [ -n "$ICON_WORK" ]; then
  cp "$ICON_WORK/compiled/Assets.car" "$APP/Contents/Resources/"
fi
cp "$PLIST" "$APP/Contents/"
plutil -lint "$APP/Contents/Info.plist"
[ -f "$APP/Contents/Resources/$ICON.icns" ] || fail "$APP has no icon in its resources"

# Anything beside Contents in the bundle's root breaks the signature.
if [ "$(ls -A "$APP")" != "Contents" ]; then
  echo "bundle.sh: $APP holds more than Contents" >&2
  exit 1
fi

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
# Read whole before it is searched: a search that stops at the first match
# would end the pipe early and fail the script under pipefail.
SIGNATURE="$(codesign --display --verbose=2 "$APP" 2>&1)"
case "$SIGNATURE" in
  *Signature=adhoc*) ;;
  *)
    echo "bundle.sh: $APP is not ad-hoc signed" >&2
    exit 1
    ;;
esac

echo "bundle.sh: wrote $APP"
