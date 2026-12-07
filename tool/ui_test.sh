#!/usr/bin/env bash
# Run the hermetic UI tests against the real macOS app and an in-process fake
# object server. Needs no credentials and never talks to a real server.
#
# Note: this builds into the same build/ dir as `flutter run`; quit a running
# dev instance first (the script stops if one is running from build/). A copy
# installed elsewhere can stay open: tests use mock storage, not its settings.
set -euo pipefail
cd "$(dirname "$0")/.."
if pgrep -f "$PWD/build/.*/dbbasic_scroll" >/dev/null; then
  echo "A dbbasic_scroll instance is running from build/; quit it first (it shares build/)." >&2
  exit 2
fi
# "all": every UI test file, one flutter invocation each (macOS can't start a
# second app within one invocation: "Unable to start the app on the device").
if [[ "${1:-}" == "all" ]]; then
  shift
  status=0
  for f in integration_test/connect_flow_test.dart integration_test/screen_sweep_test.dart; do
    echo "=== $f"
    flutter test "$f" -d macos "$@" || status=$?
  done
  exit $status
fi
# "sandbox": the real-server suite against tool/desk_sandbox.sh (local only).
# "sweep": every screen, password-signed-in (sandbox started with SESSION_ADMIN=1).
# "genui": the server's generative UI (apps launcher, views, blocks) natively.
# "versions": object version history (sandbox started with SOURCE_WRITES=1).
# "live": the live object screen (sandbox started with SOURCE_WRITES=1).
# "map": the package map (sandbox started with SOURCE_WRITES=1).
# "rules": Permissions rules, with a require rule (sandbox 39fe774+).
# "api": the API screen sends a request and colours the answer.
# "ai": AI Chat's model and effort pickers (no provider key: nothing billed).
if [[ "${1:-}" == "sandbox" || "${1:-}" == "sweep" || "${1:-}" == "genui" || "${1:-}" == "versions" || "${1:-}" == "live" || "${1:-}" == "map" || "${1:-}" == "rules" || "${1:-}" == "api" || "${1:-}" == "ai" ]]; then
  file=integration_test/sandbox_test.dart
  [[ $1 == sweep ]] && file=integration_test/sandbox_sweep_test.dart
  [[ $1 == genui ]] && file=integration_test/generative_ui_test.dart
  [[ $1 == versions ]] && file=integration_test/object_versions_test.dart
  [[ $1 == live ]] && file=integration_test/live_object_test.dart
  [[ $1 == map ]] && file=integration_test/package_map_test.dart
  [[ $1 == rules ]] && file=integration_test/policy_rules_test.dart
  [[ $1 == api ]] && file=integration_test/api_response_test.dart
  [[ $1 == ai ]] && file=integration_test/ai_chat_test.dart
  shift
  SB=build/desk-sandbox
  [[ -s $SB/admin_token ]] || { echo "start it first: tool/desk_sandbox.sh start" >&2; exit 2; }
  exec flutter test "$file" -d macos \
    --dart-define=SANDBOX_API_KEY="$(cat $SB/dan_api_key)" \
    --dart-define=SANDBOX_ADMIN_TOKEN="$(cat $SB/admin_token)" \
    --dart-define=SANDBOX_PASSWORD="$(cat $SB/dan_password)" "$@"
fi
# "lab": the scroll-lab boxes (users :8221, broken :8222, older :8223), made-up
# data that may be written. Credentials file: SCROLL_LAB_CREDENTIALS in .env.
# Values go in as --dart-defines and are never printed.
if [[ "${1:-}" == "lab" ]]; then
  shift
  creds=$(sed -n 's/^SCROLL_LAB_CREDENTIALS=//p' .env 2>/dev/null | tail -1)
  creds=${creds/#\~/$HOME}
  [[ -s "$creds" ]] || { echo "set SCROLL_LAB_CREDENTIALS in .env" >&2; exit 2; }
  set -a; . "$creds"; set +a
  file=integration_test/lab_test.dart
  if [[ "${1:-}" == *.dart ]]; then file="$1"; shift; fi
  exec flutter test "$file" -d macos \
    --dart-define=LAB_ANN_TOKEN="${USERS_ANN_TOKEN:-}" \
    --dart-define=LAB_BOB_TOKEN="${USERS_BOB_TOKEN:-}" \
    --dart-define=LAB_USERS_ADMIN_TOKEN="${USERS_ADMIN_TOKEN:-}" \
    --dart-define=LAB_BROKEN_ADMIN_TOKEN="${BROKEN_ADMIN_TOKEN:-}" \
    --dart-define=LAB_BROKEN_ANN_TOKEN="${BROKEN_ANN_TOKEN:-}" \
    --dart-define=LAB_OLDER_ADMIN_TOKEN="${OLDER_ADMIN_TOKEN:-}" "$@"
fi
# Optional first arg: a specific test file (default: the connect-flow suite).
target=integration_test/connect_flow_test.dart
if [[ "${1:-}" == *.dart ]]; then target="$1"; shift; fi
exec flutter test "$target" -d macos "$@"
