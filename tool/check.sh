#!/usr/bin/env bash
# Static analysis and unit/widget test gate. No device or emulator needed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ ! -e .env ] || [ ! -f .dart_tool/package_config.json ]; then
  tool/setup.sh
fi

tool/flutter analyze --no-fatal-infos
tool/flutter test
echo "All checks passed"
