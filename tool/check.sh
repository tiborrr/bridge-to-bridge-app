#!/usr/bin/env bash
# Static analysis and unit/widget test gate. No device or emulator needed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ ! -e .env ] || [ ! -f .dart_tool/package_config.json ]; then
  tool/setup.sh
fi

# Run analyzer in single-line mode: fail on errors, warnings, and any info
# other than Flutter 3.50's transitional `package:flutter/material.dart` deprecation.
if ! analyze_output="$(tool/flutter analyze --no-fatal-infos --machine 2>&1)"; then
  printf '%s\n' "$analyze_output" >&2
  exit 1
fi
unexpected_infos="$(
  printf '%s\n' "$analyze_output" \
    | grep -E '^[[:space:]]*info • ' \
    | grep -v "'package:flutter/material.dart' is deprecated" \
    || true
)"
if [ -n "$unexpected_infos" ]; then
  printf '%s\n' "$unexpected_infos" >&2
  echo "Analyzer reported unexpected info lints." >&2
  exit 1
fi
material_infos="$(
  printf '%s\n' "$analyze_output" \
    | grep -c "'package:flutter/material.dart' is deprecated" \
    || true
)"
echo "Analyzer passed (0 errors, 0 warnings, 0 actionable infos; ${material_infos} transitional material.dart deprecation infos ignored)."

tool/flutter test
echo "All checks passed"
