#!/usr/bin/env bash
# A throwaway replication pair of REAL object servers on this machine, for
# testing Scroll's Replication screen and notices. Never touches shared data.
#
#   tool/replication_pair.sh start [commit]  # default: 0710db3 (replication v1)
#   tool/replication_pair.sh failover        # stop A, promote B, restart A
#                                            # (A's peer probe then fences it)
#   tool/replication_pair.sh status
#   tool/replication_pair.sh stop
#
# Box A (primary) on 127.0.0.1:${PAIR_PORT_A:-18111}, box B (follower of A) on
# ${PAIR_PORT_B:-18112}. Each has a server and a daemon, its own data dir and
# admin token, and the other as its peer for the probe. Replicates notes and
# tasks over plain http (DBBASIC_REPLICATION_ALLOW_HTTP, loopback only).
# Everything lives in build/repl-pair (gitignored); secrets are 0600 files
# there, never printed: a/admin_token, b/admin_token, the drk_ keys.
#
# Needs what tool/desk_sandbox.sh needs: SERVER_REPO / SCROLL_SERVER_REPO= and
# SANDBOX_PYTHON / SCROLL_SANDBOX_PYTHON= (in .env).
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${SERVER_REPO:-} && -f .env ]]; then
  SERVER_REPO=$(sed -n 's/^SCROLL_SERVER_REPO=//p' .env | tail -1)
  SERVER_REPO=${SERVER_REPO/#\~/$HOME}
fi
if [[ -z ${SANDBOX_PYTHON:-} && -f .env ]]; then
  SANDBOX_PYTHON=$(sed -n 's/^SCROLL_SANDBOX_PYTHON=//p' .env | tail -1)
  SANDBOX_PYTHON=${SANDBOX_PYTHON/#\~/$HOME}
fi
PY=${SANDBOX_PYTHON:-python3}
if [[ $PY == */* ]]; then PY="$(cd "$(dirname "$PY")" && pwd)/$(basename "$PY")"
else PY=$(command -v "$PY"); fi
P=build/repl-pair
PORT_A=${PAIR_PORT_A:-18111}
PORT_B=${PAIR_PORT_B:-18112}
URL_A=http://127.0.0.1:$PORT_A
URL_B=http://127.0.0.1:$PORT_B
COLLECTIONS=notes,tasks

port_of() { [[ $1 == a ]] && echo "$PORT_A" || echo "$PORT_B"; }
url_of() { [[ $1 == a ]] && echo "$URL_A" || echo "$URL_B"; }

# The environment for box $1; $2 = "follower" makes it follow the other box.
box_env() {
  local box=$1 role=$2 abs other
  abs=$(cd $P/$box && pwd)
  [[ $box == a ]] && other=$URL_B || other=$URL_A
  env_args=(
    DBBASIC_ADMIN_TOKEN="$(cat $P/$box/admin_token)"
    DBBASIC_DATA_DIR="$abs/data" DBBASIC_OBJECTS_DIR="$abs/objects"
    DBBASIC_PACKAGES_DIR="$(cd $P/code && pwd)/packages"
    DBBASIC_COOKIE_SECURE=false PYTHONDONTWRITEBYTECODE=1
    DBBASIC_ENABLE_PACKAGE_INSTALLS=true
    DBBASIC_ENABLE_REPLICATION=true
    DBBASIC_REPLICATION_COLLECTIONS=$COLLECTIONS
    DBBASIC_REPLICATION_ALLOW_HTTP=true
    DBBASIC_REPLICATION_PROBE_SECONDS=5
    DBBASIC_REPLICATION_DIGEST_INTERVAL_SECONDS=30
  )
  # The probe needs a key the other box issued (made during start).
  if [[ -s $P/$box/peer_key ]]; then
    env_args+=(DBBASIC_REPLICATION_PEERS="$other"
               DBBASIC_REPLICATION_PEER_KEY_FILE="$abs/peer_key")
  fi
  if [[ $role == follower ]]; then
    env_args+=(DBBASIC_FOLLOWER_OF="$other"
               DBBASIC_FOLLOWER_KEY_FILE="$abs/follower_key")
  fi
}

kill_box() {
  local box=$1 port
  port=$(port_of "$box")
  local pid
  for what in daemon server; do
    if [[ -f $P/$box/$what.pid ]]; then
      pid=$(cat $P/$box/$what.pid)
      kill "$pid" 2>/dev/null || true
      # uvicorn waits for open connections (the peer probe) before it exits.
      for _ in $(seq 80); do kill -0 "$pid" 2>/dev/null || break; sleep 0.25; done
      kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f $P/$box/$what.pid
  done
  for _ in $(seq 40); do lsof -nP -t -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 || break; sleep 0.25; done
  # The daemon's heartbeat must age before some CLI acts; give it a moment.
  sleep 1
}

run_box() {
  local box=$1 role=$2 abs port url
  abs=$(cd $P/$box && pwd); port=$(port_of "$box"); url=$(url_of "$box")
  box_env "$box" "$role"
  # An old server still on the port would answer the health check below.
  if lsof -nP -t -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "port $port is still in use; box $box not restarted" >&2; exit 1
  fi
  # exec, so $! is the server itself (not a subshell): stop must kill it.
  (cd $P/code && exec env "${env_args[@]}" nohup "$PY" -m uvicorn object_server:app \
     --host 127.0.0.1 --port "$port" --log-level info) < /dev/null >> "$abs/server.log" 2>&1 &
  echo $! > "$abs/server.pid"
  for _ in $(seq 60); do curl -sf -m 2 "$url/health" >/dev/null && break; sleep 0.5; done
  curl -sf -m 2 "$url/health" >/dev/null ||
    { echo "box $box failed to start; see $P/$box/server.log" >&2; tail -20 "$abs/server.log" >&2; exit 1; }
  (cd $P/code && exec env "${env_args[@]}" nohup "$PY" object_daemon.py) \
     < /dev/null >> "$abs/daemon.log" 2>&1 &
  echo $! > "$abs/daemon.pid"
  echo "box $box up at $url as $role"
}

admin() { # admin <box> <method> <path> [json]
  local box=$1 method=$2 path=$3 data=${4:-} url
  url=$(url_of "$box")
  # The token goes in through a header file, not the command line.
  local hdr; hdr=$(mktemp "$P/hdr.XXXXXX"); chmod 600 "$hdr"
  printf 'Authorization: Token %s\n' "$(cat $P/$box/admin_token)" > "$hdr"
  if [[ -n $data ]]; then
    curl -s -m 30 -X "$method" -H @"$hdr" -H 'Content-Type: application/json' -d "$data" "$url$path"
  else
    curl -s -m 30 -X "$method" -H @"$hdr" "$url$path"
  fi
  rm -f "$hdr"
}

# Issue a drk_ key on box $1 for collections $2 (JSON list), into file $3.
issue_key() {
  (umask 077
   admin "$1" POST /admin/replication/keys "{\"name\":\"scroll-pair\",\"collections\":$2}" |
   python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("key") or (d.get("replication_key") or {}).get("key",""), end="")' > "$3")
  [[ -s $3 ]] || { echo "could not issue a replication key on box $1" >&2; exit 1; }
}

role_of() {
  admin "$1" GET /admin/replication | python3 -c '
import json,sys
r=json.load(sys.stdin).get("replication") or {}
p=r.get("probe") or {}
print("role=%s epoch=%s state=%s probe=%s" % (r.get("role"), r.get("epoch"), r.get("state"), p.get("last_result")))' 2>/dev/null || echo "not answering"
}

# Servers and daemons left behind by an interrupted run (pid files lost):
# only processes whose working directory is this pair's code.
kill_orphans() {
  local code pid cwd
  [[ -d $P/code ]] || return 0
  code=$(cd $P/code && pwd)
  for pid in $(pgrep -f 'uvicorn object_server:app|object_daemon.py' || true); do
    cwd=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
    [[ $cwd == "$code" ]] && kill "$pid" 2>/dev/null && echo "stopped leftover process $pid"
  done
  return 0
}

case "${1:-}" in
  stop) for b in a b; do [[ -d $P/$b ]] && kill_box $b; done; kill_orphans; echo "pair stopped"; exit 0 ;;
  status)
    for b in a b; do echo "box $b ($(url_of $b)): $(role_of $b)"; done; exit 0 ;;
  failover)
    epoch=$(admin b GET /admin/replication | python3 -c 'import json,sys; print(json.load(sys.stdin)["replication"]["epoch"])')
    kill_box a; echo "box a stopped (the lost primary)"
    admin b POST /admin/replication/promote \
      "{\"expected_epoch\":$epoch,\"primary_is_stopped\":true}" |
      python3 -c 'import json,sys; d=json.load(sys.stdin); print("promote b:", d.get("status"), d.get("role"), d.get("code") or "", "epoch", d.get("epoch"))'
    kill_box b; run_box b primary
    run_box a primary
    echo "waiting for box a's probe to fence it..."
    for _ in $(seq 30); do role_of a | grep -q 'role=fenced' && break; sleep 1; done
    for b in a b; do echo "box $b: $(role_of $b)"; done
    exit 0 ;;
  start) ;;
  *) echo "usage: $0 start [commit]|failover|status|stop" >&2; exit 2 ;;
esac

COMMIT=${2:-0710db3}
if [[ -z ${SERVER_REPO:-} ]] || ! git -C "$SERVER_REPO" rev-parse --git-dir >/dev/null 2>&1; then
  echo "object server repo not found: set SERVER_REPO, or SCROLL_SERVER_REPO= in .env" >&2; exit 2
fi
"$PY" -c 'import uvicorn, websockets' 2>/dev/null ||
  { echo "$PY can't import uvicorn/websockets (see tool/desk_sandbox.sh)" >&2; exit 2; }
for b in a b; do [[ -d $P/$b ]] && kill_box $b; done
kill_orphans
for port in $PORT_A $PORT_B; do
  if lsof -nP -t -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "port $port is busy; set PAIR_PORT_A / PAIR_PORT_B" >&2; exit 1
  fi
done
rm -rf $P && mkdir -p $P/code
git -C "$SERVER_REPO" archive "$COMMIT" | tar -x -C $P/code
echo "$COMMIT" > $P/commit
for b in a b; do
  mkdir -p $P/$b/data $P/$b/objects
  (umask 077; head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32 > $P/$b/admin_token)
done

# A: primary with packages and a few rows.
run_box a primary
for p in app-nav app-notes app-tasks; do
  echo "a: package $p $(admin a POST /packages/$p/install | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status"))')"
done
for i in 1 2 3; do
  body="{\"title\":\"Pair note $i\",\"content\":\"made-up data\"}"
  result=$(admin a POST /admin/collections/notes/records "$body" |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("error") or "")')
  echo "a: note $i $result"
done
issue_key a '["notes","tasks"]' $P/b/follower_key

# B: follower of A from the start (so package seeds are skipped there).
run_box b follower
for p in app-nav app-notes app-tasks; do
  echo "b: package $p $(admin b POST /packages/$p/install | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status"))')"
done
# Peer keys for the probe: each box issues one to the other.
issue_key b '["notes"]' $P/a/peer_key
issue_key a '["notes"]' $P/b/peer_key
# Restart both so they pick up their peers.
kill_box a; run_box a primary
kill_box b; run_box b follower
echo "waiting for b's first pull..."
for _ in $(seq 40); do role_of b | grep -q 'state=ok' && break; sleep 1; done
for b in a b; do echo "box $b: $(role_of $b)"; done
