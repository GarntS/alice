#!/usr/bin/env bash
# Headless lifecycle regression harness for Alice.
#
# Runs the real runner with a probe Dart entrypoint (rather than the bar UI) in
# an isolated nested Sway compositor, then drives output topology changes and
# asserts session continuity, generation reuse and stale-identity rejection.
#
# Prerequisites:
#   - Run inside `nix develop` (provides GTK/ALSA/DBUS libraries for the runner).
#   - A prepared probe bundle: the application bundle (alicebar + data/ +
#     lib/) whose data/flutter_assets contains the kernel built from
#     openspec/changes/decouple-engine-output-lifecycle/evidence/runner_lifecycle_probe.dart.
#
# Usage:
#   test/lifecycle/run_headless_lifecycle.sh <probe-bundle-dir>
#
# The script never touches a live session: it creates its own XDG_RUNTIME_DIR,
# WAYLAND_DISPLAY and SWAYSOCK, and it only signals the PIDs it started.

set -euo pipefail

BUNDLE_DIR="${1:?usage: $0 <probe-bundle-dir>}"
BUNDLE_DIR="$(cd "$BUNDLE_DIR" && pwd)"
APP="$BUNDLE_DIR/alicebar"
[[ -x "$APP" ]] || { echo "missing executable: $APP" >&2; exit 2; }

ROOT="$(mktemp -d /tmp/alice-lifecycle.XXXXXX)"
RUNTIME_DIR="$ROOT/run"
SWAY_CONF="$ROOT/sway.conf"
APP_LOG="$ROOT/app.log"
SWAY_LOG="$ROOT/sway.log"
SWAY_PID=""

cleanup() {
  if [[ -n "$SWAY_PID" ]] && kill -0 "$SWAY_PID" 2>/dev/null; then
    kill -TERM "$SWAY_PID" 2>/dev/null || true
    wait "$SWAY_PID" 2>/dev/null || true
  fi
  echo "logs kept in $ROOT"
}
trap cleanup EXIT

msg() { printf '\n== %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
assert_log() { grep -q "$1" "$APP_LOG" || fail "missing log: $1"; }
sway_msg() { swaymsg "$@" >/dev/null; }

mkdir -p "$RUNTIME_DIR"
chmod 700 "$RUNTIME_DIR"
printf 'output HEADLESS-1 resolution 1280x800\n' >"$SWAY_CONF"

msg "start isolated headless compositor"
XDG_RUNTIME_DIR="$RUNTIME_DIR" \
WLR_BACKENDS=headless \
WLR_LIBINPUT_NO_DEVICES=1 \
WLR_RENDERER=pixman \
  sway -d -c "$SWAY_CONF" >"$SWAY_LOG" 2>&1 &
SWAY_PID=$!
for _ in $(seq 1 40); do
  [[ -S "$RUNTIME_DIR"/wayland-1 ]] && break
  sleep 0.25
done
[[ -S "$RUNTIME_DIR/wayland-1" ]] || fail "compositor did not start"
export XDG_RUNTIME_DIR="$RUNTIME_DIR"
export WAYLAND_DISPLAY=wayland-1
export SWAYSOCK
SWAYSOCK="$(ls "$RUNTIME_DIR"/sway-ipc.*.sock | head -1)"
export GDK_BACKEND=wayland
export FLUTTER_LINUX_RENDERER=software

sway_msg create_output HEADLESS-2
sleep 1

run_app() {
  local quit_ms="$1" stale_gen="$2" skip_hide="${3:-0}"
  : >"$APP_LOG"
  env \
    PROBE_VALID_GENERATION=1 \
    PROBE_STALE_GENERATION="$stale_gen" \
    PROBE_SKIP_HIDE="$skip_hide" \
    PROBE_QUIT_AFTER_MS="$quit_ms" \
    timeout -s TERM 60 "$APP" >"$APP_LOG" 2>&1 &
  APP_PID=$!
}

wait_app() {
  local status=0
  wait "$APP_PID" || status=$?
  [[ "$status" == 0 ]] || fail "runner exited unexpectedly (status $status); see $APP_LOG"
}

msg "scenario A: two -> one -> zero -> one -> two outputs, panel retirement, stale request"
sway_msg output HEADLESS-1 enable
sway_msg output HEADLESS-2 enable
sleep 1
run_app 24000 1 1
sleep 6
sway_msg output HEADLESS-2 disable
sleep 2
sway_msg output HEADLESS-1 disable
sleep 2
sway_msg output HEADLESS-1 enable
sleep 2
sway_msg output HEADLESS-2 enable
wait_app
assert_log "Alice session hold acquired"
assert_log "generation=1"
assert_log "generation=3"
assert_log "generation=4"
assert_log "dismissing panel"
assert_log "stale anchor rejected gen=1"
assert_log "explicit shutdown requested (outputs=2)"
assert_log "session hold released"
grep -q "heartbeat 22" "$APP_LOG" || fail "Dart did not survive the topology churn"

msg "scenario B: zero-output startup, output return, zero outputs, shutdown at zero"
APP_LOG="$ROOT/app-zero.log"
sway_msg output HEADLESS-1 disable
sway_msg output HEADLESS-2 disable
sleep 1
run_app 14000 1 0
sleep 5
sway_msg output HEADLESS-1 enable
sleep 4
sway_msg output HEADLESS-1 disable
wait_app
assert_log "session hold acquired"
assert_log "implicit bar bound (view=0 generation=1"
assert_log "showPanel rejected gen=1"
assert_log "explicit shutdown requested (outputs=0)"
assert_log "session hold released"

msg "all headless lifecycle checks passed"
