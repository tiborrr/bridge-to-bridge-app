# Agent Guidelines for Bridge to Bridge App

## Verification & Pre-Flight Gate
Before finishing a task or opening a PR:
- Run `tool/check.sh` (ensures `.env` and packages exist, runs strict `flutter analyze` failing on errors, warnings, and any actionable info lints, and runs `tool/flutter test`). It must end with `All checks passed`.
- For UI changes, also run `STRICT_LAYOUT=1 tool/screenshots.sh` (fails on `RenderFlex` overflows, matching CI) and inspect the generated PNGs in `build/screenshots/`. Filter to one screen with `tool/screenshots.sh --plain-name <name>`.

## Setup & Toolchain
- Run `tool/setup.sh` first in any fresh checkout or worktree (safe to repeat; T3 Code runs it on worktree creation). It links `.env` from the main checkout when present, otherwise copies `.env.example`, and runs `tool/flutter pub get`.
- Use `tool/flutter` instead of bare `flutter`. The repo pins Flutter in `.mise.toml`; `tool/flutter` resolves the pinned `mise` install, a compatible SDK on `PATH`, or downloads the pinned SDK into `~/.cache/bridge-to-bridge-app`.
- `.env` is bundled as a Flutter asset (`pubspec.yaml`) and gitignored. Real keys are `API_BASE_URL` and `KEYCLOAK_URL` (see `.env.example`); `WebsocketService` derives `ws(s)://` from `API_BASE_URL`.

## UI Screenshots (Headless)
- `tool/screenshots.sh` runs `tool/screenshot_test.dart` offline (stubbed services, offline map tiles, loaded Material/Roboto fonts) and writes PNGs for all key screens to `build/screenshots/`.
- `tool/screenshot_test.dart` lives under `tool/` so regular `tool/flutter test` stays fast and never reports skipped tests.

## Platform Build Policy
- **Build macOS and iOS locally on the MacBook, never on GitHub runners** (hosted or self-hosted). Keep `macos-*` runners out of `.github/workflows/`. Verify Apple builds locally with `tool/flutter build ios --no-codesign` or `tool/flutter build macos`.

## Companion Repository
- Backend API, WebSocket sync, and Keycloak integration live in `tiborrr/bridge-to-bridge-api` (`~/Repositories/bridge-to-bridge-api`). Check backend contracts there when changing models or endpoints in `lib/services/api_service.dart` or `lib/services/websocket_service.dart`.
