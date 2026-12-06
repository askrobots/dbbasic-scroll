#!/usr/bin/env bash
# What Scroll shows on the scroll-lab "broken" box (:8222) when the server
# can't read its permission policy or its identity store, as the admin and
# as a user. Switches the box with the lab's make_broken.sh (needs docker)
# and leaves it healthy. The lab folder: SCROLL_LAB_CREDENTIALS in .env.
#
#   tool/lab_broken.sh [policy|identity|healthy ...]
set -euo pipefail
cd "$(dirname "$0")/.."
creds=$(sed -n 's/^SCROLL_LAB_CREDENTIALS=//p' .env 2>/dev/null | tail -1)
lab=$(dirname "${creds/#\~/$HOME}")
[[ -x $lab/make_broken.sh ]] || { echo "lab not found; set SCROLL_LAB_CREDENTIALS in .env" >&2; exit 2; }
command -v docker >/dev/null || export PATH="/usr/local/bin:$PATH"
states=("$@"); [[ ${#states[@]} -gt 0 ]] || states=(policy identity)
status=0
trap '(cd "$lab" && ./make_broken.sh healthy >/dev/null)' EXIT
for st in "${states[@]}"; do
  (cd "$lab" && ./make_broken.sh "$st" | tail -1)
  for who in admin ann; do
    echo "=== $st as $who"
    tool/ui_test.sh lab integration_test/lab_broken_test.dart \
      --dart-define=LAB_BROKEN_AS=$who --dart-define=LAB_BROKEN_STATE=$st || status=$?
  done
done
exit $status
