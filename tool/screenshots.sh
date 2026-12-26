#!/usr/bin/env bash
# Captures deterministic UI screenshots for all key screens into
# build/screenshots/*.png without needing a device, emulator, or network.
#
# Usage:
#   tool/screenshots.sh                       # capture all screens
#   tool/screenshots.sh --plain-name login    # capture matching screen(s)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ ! -e .env ] || [ ! -f .dart_tool/package_config.json ]; then
  tool/setup.sh
fi

mkdir -p build/screenshots
if [ "$#" -eq 0 ]; then
  rm -f build/screenshots/*.png
fi

tool/flutter test tool/screenshot_test.dart "$@"

echo ""
echo "Screenshots written to build/screenshots/:"
ls -lh build/screenshots/*.png
