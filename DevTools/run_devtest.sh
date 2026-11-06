#!/bin/zsh
# Builds and runs the offline develop harness on macOS.
# Lets you tune RawDeveloper's look against sample DNGs without a device.
#
# Usage: DevTools/run_devtest.sh <input.dng>
set -euo pipefail

DNG="${1:?usage: run_devtest.sh <input.dng>}"
OUTDIR="$(mktemp -d)"

SDK="$(xcrun --show-sdk-path --sdk macosx)"
swiftc -O -sdk "$SDK" -default-isolation MainActor \
  DevTools/rawdev/main.swift RawShot/RawDeveloper.swift RawShot/DevelopedPhoto.swift \
  -o "$OUTDIR/rawdev"

"$OUTDIR/rawdev" "$DNG" "$OUTDIR/dev.jpg" "$OUTDIR/preview.png"
echo "output in $OUTDIR:"
ls -la "$OUTDIR"
