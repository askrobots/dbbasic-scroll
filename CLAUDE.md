# CLAUDE.md — DBBASIC Scroll

Flutter (macOS) operator console for the DBBASIC Object Server. See README.md for features.

Machine-specific facts (where the server repo and local Docker stacks live, ports, where tokens
are kept, peer Claude sessions) are in `CLAUDE.local.md`, which is not committed. Keep local paths,
hostnames and IPs out of tracked files and commit messages; put them there or in `.env`.

## Commands
- `flutter run -d macos` (run from the project root: the Connect screen pre-fills from `./.env`)
- `flutter test` — unit and widget tests
- `dart analyze`, `dart format`
- The `run` skill launches and drives the app.

## Testing, from cheapest to most real
1. `flutter test` — no server needed. The `sandbox_contract_test` cases skip without a sandbox.
2. `tool/ui_test.sh` / `tool/ui_test.sh all` — the real macOS app against an in-process fake server.
3. Throwaway real server: `tool/desk_sandbox.sh start [commit]` (default: the desk's commit), then
   - `tool/sandbox_contract.sh` — API contract (admin token and API key)
   - `tool/ui_test.sh sandbox|sweep|genui|versions` — GUI suites.
     `sweep` needs the sandbox started with `SESSION_ADMIN=1`, `versions` with `SOURCE_WRITES=1`.
   - `tool/desk_sandbox.sh stop` when done.
   The script needs the object server repo (`SERVER_REPO` or `SCROLL_SERVER_REPO=` in `.env`) and a
   Python with uvicorn + websockets (`SANDBOX_PYTHON` or `SCROLL_SANDBOX_PYTHON=` in `.env`).
   It generates fresh secrets into `build/desk-sandbox/` on every start; never print them.
4. Read-only sweep of a real server:
   `tool/ui_test.sh integration_test/live_vm_sweep_test.dart --dart-define=SCROLL_LIVE=true
   --dart-define=SCROLL_LIVE_URL=<url>/ [--dart-define=SCROLL_LIVE_TOKEN=...]`
   (uses a saved connection for that URL, or makes one from the token). GETs only.

Only one macOS integration test can run at a time (they share `build/`); quit a running
`dbbasic_scroll` first.

## Rules
- Never print or commit tokens, passwords or API keys. Read them into shell variables and mask any
  output that might echo them. Don't list process arguments of test runs: `--dart-define` values
  carry the sandbox secrets.
- Writes (POST/PUT/DELETE) only against the throwaway sandbox. Shared servers, local or remote, get
  GETs only unless Dan says otherwise.
- Production (object.dbbasic.com and friends): no deploys, code pulls or restarts without asking
  Dan. Records and files only, back up a record before a PUT, dry-run first.

## Things learned
- A tappable `ListTile`/`ExpansionTile` on a coloured panel (`Container(color: ...)`) hides its
  highlight and ripple, and Flutter asserts in debug. Wrap the tile in
  `Material(type: MaterialType.transparency, child: ...)`.
- The sandbox sweep once hung with no error on the Files screen and passed on re-run. It now prints
  a line per screen, so a repeat shows where it stops.
- Server auth: Scroll sends `Authorization: Bearer <admin token or API key>`, or `Token <...>` for a
  platform (askrobots) identity-source token. On an admin-gated route the server answers 401 for a
  valid but insufficient credential, so 401 there usually means "locked", not "signed out".
- With permission enforcement on, a fresh server denies non-admin traffic until a policy exists or
  packages are installed; the admin token still works for bootstrap.
