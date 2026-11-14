# Display lifecycle regression procedure

Alice keeps one engine session and its services alive across output topology
changes. The pinned Flutter embedder only allows one immortal implicit view, so
that view's host window is hidden when no output exists and re-bound to a
returning output with a fresh presentation generation. This document records
how the behavior is verified and how to reproduce the original failure safely.

## What "pass" looks like

1. The process ID does not change across the topology event (no restart).
2. The log contains no `Alice explicit shutdown requested` unless shutdown was
   actually requested.
3. Returning outputs produce new `Alice implicit bar bound` / `Alice secondary
   bar created` lines with **new, larger generation values**.
4. There is exactly one 44 px bar per active output, no duplicate bars, and no
   bar on a removed output.
5. A panel or tray menu can be opened from every active bar, and a panel whose
   source output disappeared is dismissed rather than left open on another
   monitor.
6. With zero outputs the process keeps running (session hold) and exits cleanly
   only when shutdown is requested.

Failures that are *not* output-lifecycle failures: GPU/EGL errors, DRM master
loss, `wl_display` connection loss, or the compositor itself exiting. Record
those separately; they require restarting the compositor/GPU stack, not Alice.

## Automated coverage

Run from the repository root:

```sh
# Planner/topology model (zero-output startup, 2→1→0→1→2, duplicates,
# close/removal ordering, fresh generations).
nix develop --command bash -c '
  clang++ -std=c++17 -Wall -Wextra linux/runner/tests/alice_topology_test.cc \
    linux/runner/alice_topology.cc -o /tmp/alice_topology_test &&
  /tmp/alice_topology_test'

# Or through CMake:
nix develop --command bash -c '
  cd build/linux/x64/debug &&
  cmake -DALICE_BUILD_TESTS=ON . &&
  cmake --build . --target alice_topology_test &&
  ./intermediates_do_not_run/alice_topology_test'

# Rust presentation snapshot/generation filtering and the existing platform
# tests.
nix develop --command bash -c 'cd native && cargo test -p alice_platform --lib'

# Dart identity publication, stale-panel handling, channel payloads.
nix develop --command bash -c 'flutter analyze && flutter test'
```

The runner-level and packaged headless runs are recorded in
`openspec/changes/decouple-engine-output-lifecycle/evidence/` with reproduction
steps in that directory's `README.md`.

## Headless packaged run (safe, no visible outputs)

Use an isolated compositor and runtime directory; this never touches a live
session.

```sh
mkdir -p /tmp/alice-lifecycle/run && chmod 700 /tmp/alice-lifecycle/run
printf 'output HEADLESS-1 resolution 1280x800\n' > /tmp/alice-lifecycle/sway.conf

XDG_RUNTIME_DIR=/tmp/alice-lifecycle/run \
WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
  sway -d -c /tmp/alice-lifecycle/sway.conf &   # $! is the compositor PID

sleep 5
export XDG_RUNTIME_DIR=/tmp/alice-lifecycle/run
export WAYLAND_DISPLAY=wayland-1
export SWAYSOCK=$(ls /tmp/alice-lifecycle/run/sway-ipc.*.sock)

swaymsg create_output HEADLESS-2
sleep 2
# Package under test: nix build .#alicebar
/nix/store/...-alicebar-*/bin/alicebar &   # $APP_PID
sleep 5
swaymsg output HEADLESS-2 disable   # one bar retires, session continues
sleep 3
swaymsg output HEADLESS-1 disable   # zero outputs, session must survive
sleep 3
swaymsg output HEADLESS-1 enable    # implicit host rebound, new generation
sleep 3
swaymsg output HEADLESS-2 enable    # fresh secondary presentation
sleep 3
swaymsg create_output HEADLESS-3   # hot-plugged output
sleep 3

ps -p "$APP_PID"     # must still exist with the same PID
kill -TERM "$APP_PID"
kill -TERM <compositor PID>          # only the isolated compositor
```

Inspect Alice's stderr for the `Alice ...` lifecycle lines. Without a GPU the
engine may not present frames; the lifecycle assertions above still hold.

## Live Sway procedure

> Safeguard first: disabling the only output of a live session can leave you
> without a screen. Use a second machine/SSH/TTY, or a nested compositor. While
> testing, keep a restore loop armed:
>
> ```sh
> ( sleep 30; swaymsg output DP-1 enable; swaymsg create_output HEADLESS-2 ) &
> ```
>
> Record `swaymsg -t get_outputs` before changing anything.

1. Start Alice from a terminal and record its PID (`pgrep -n alicebar`).
2. Disable a secondary output: `swaymsg output DP-2 disable`. Confirm the PID is
   unchanged, the bar on DP-2 disappears, and bars on other outputs remain
   usable. Re-enable it and confirm a new `implicit`/`secondary` bar line with a
   larger generation.
3. Disable all outputs (only with an out-of-band restore path):
   `swaymsg output '*' disable`, then re-enable them one by one. Alice must stay
   alive with zero outputs and render a bar on the first returning output.
4. Monitor power cycle (if supported): `swaymsg output DP-2 power off`, wait,
   `swaymsg output DP-2 power on`. Same continuity checks.
5. Hot-plug: unplug/replug a monitor. Confirm one bar appears on the returning
   output with no duplicate bars and no restart.
6. Sleep/resume (the original report): `systemctl suspend`, wake, then check the
   PID and log. If a separate GPU/connection error appears in the log, note it
   as a distinct failure rather than an output-lifecycle regression.
7. Interact with the returned bar: open and close a panel and a tray menu; a
   panel opened before the output disappeared must not reappear.

## Restoration

- Enable outputs: `swaymsg output <name> enable`.
- Recreate removed outputs: `swaymsg create_output <name>` (headless only).
- Reload compositor configuration: `swaymsg reload`.
- If a display stays dark, switch to another TTY (`Ctrl+Alt+F2`) or SSH in and
  re-enable the output; the compositor itself is still running.
- Stop Alice only by PID (or its normal UI/power action). Never use
  `pkill`/`killall` with a process name, and never stop a compositor by name.
