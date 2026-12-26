#!/usr/bin/env bash
# Makes a fresh checkout or worktree ready to analyze and test. Safe to repeat.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ ! -e .env ]; then
  common_dir=$(git rev-parse --git-common-dir 2>/dev/null || true)
  main_env=""
  if [ -n "$common_dir" ]; then
    main_root=$(cd "$common_dir/.." && pwd)
    if [ -f "$main_root/.env" ] && [ "$main_root" != "$(pwd)" ]; then
      main_env="$main_root/.env"
    fi
  fi

  if [ -n "$main_env" ]; then
    ln -s "$main_env" .env
    echo "Linked .env -> $main_env"
  else
    cp .env.example .env
    echo "Created .env from .env.example"
  fi
fi

tool/flutter pub get
echo "Ready. Next: tool/check.sh, tool/screenshots.sh"
