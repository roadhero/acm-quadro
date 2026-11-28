#!/bin/bash
# Proves that the bundled app finds its demo reports once the directory it
# was built in is gone: builds into a temporary directory, bundles from it,
# deletes the build, then has the bundled binary load the demo device
# without opening a window.
#
# Export DEVELOPER_DIR to choose the Xcode; this script does not select one.
set -euo pipefail

cd "$(dirname "$0")/.."

WORK="$(mktemp -d "${TMPDIR:-/tmp}/acm-relocation.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The build keeps lock files for its directory in TMPDIR; they go with the rest.
mkdir "$WORK/tmp"
TMPDIR="$WORK/tmp" SCRATCH="$WORK/build" APP="$WORK/ACM.app" Scripts/bundle.sh

rm -rf "$WORK/build"
"$WORK/ACM.app/Contents/MacOS/ACM" --check-demo
codesign --verify --strict "$WORK/ACM.app"

echo "relocation-proof.sh: the bundled app loads its demo device without the build directory"
