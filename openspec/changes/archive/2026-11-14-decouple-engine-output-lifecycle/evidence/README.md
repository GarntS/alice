# Engine lifecycle feasibility evidence

These files reproduce the blocking-gate investigation (tasks 1.1–1.3), the
layer-shell retarget prototype (task 1.4), and the runner-level lifecycle
regression runs (tasks 2.3, 4.2, 5.2, 5.4 headless portion).

## Contents

### Gate and embedder behavior

- `engine_lifecycle_probe.cc` — GTK host that creates an implicit view
  (`fl_view_new`), adds/destroys non-implicit views (`fl_view_new_for_engine`),
  hides the implicit window, destroys the implicit view widget, and re-adds
  views afterwards.
- `probe_main.dart`, `probe_pubspec.yaml` — minimal debug-mode Dart app used as
  the probe kernel. It rebuilds on `onMetricsChanged` and prints view IDs and a
  1 Hz heartbeat.
- `engine_lifecycle_probe.log` — transcript summarized in `design.md`.

### Layer-shell retarget prototype

- `layer_shell_rebind_probe.cc` — layer-shell bars: implicit view on monitor 0,
  secondary view on monitor 1, output disable/re-enable, retarget of the
  implicit host while mapped, hide/retarget-while-hidden/show, fresh secondary
  after the churn.
- `layer_shell_rebind_probe.log` — result: retargeting a mapped layer-shell bar
  with `gtk_layer_set_monitor` works; the implicit view keeps rendering and the
  engine session never restarts; a fresh secondary view renders afterwards.
  The "Timed out waiting for software frame" lines are the software renderer
  catching up with the new surface size under the headless compositor.

### Runner lifecycle runs

- `runner_lifecycle_probe.dart`, `runner_lifecycle_probe_pubspec.yaml` — Dart
  entrypoint that exercises the `alice/platform` channel (`resolveTrayAnchor`,
  `showPanel`, `hidePanel`, `quit`) and prints view IDs/heartbeats. Run it with
  the real runner by replacing the bundle's `data/flutter_assets`.
- `runner_run_multi_output.log` — two outputs → panel opened with a valid
  identity → one output → zero outputs → output returns (implicit rebound with a
  **new generation**) → second output returns (fresh secondary view) → stale
  anchor rejected → explicit quit with two outputs. The open panel is dismissed
  by the retired source presentation before its native window is destroyed.
- `runner_run_zero_output_startup.log` — starts with zero outputs (no engine
  started, session hold only) → output appears (engine starts, bar bound) →
  zero outputs again (session survives) → `showPanel` carrying the now-stale
  identity is rejected → explicit quit with zero outputs.
- `packaged_run_sway.log` — Nix-packaged release build under headless Sway:
  output disable → zero outputs → output re-enable → hot-plugged third output.
  Process stays alive through the full sequence; bars are re-created with fresh
  generations (1,2 → 3,4 → 5). Terminated by the harness timeout, not by an
  unexpected exit.

## Reproduction

All commands assume an **isolated** `XDG_RUNTIME_DIR` and a private
`WAYLAND_DISPLAY`/`SWAYSOCK`. Never point `swaymsg` at a live session and never
stop compositors by process name.

```sh
# 1. Probe app bundle (debug kernel, asserts enabled).
mkdir -p /tmp/alice-probe/app/lib
cp probe_pubspec.yaml /tmp/alice-probe/app/pubspec.yaml
cp probe_main.dart /tmp/alice-probe/app/lib/main.dart
(cd /tmp/alice-probe/app && flutter pub get --offline && flutter build bundle --debug)

# 2. Bundle layout next to the probe binary.
mkdir -p /tmp/alice-probe/bundle/data
cp -r /tmp/alice-probe/app/build/flutter_assets /tmp/alice-probe/bundle/data/
cp linux/flutter/ephemeral/icudtl.dat /tmp/alice-probe/bundle/data/

# 3. Build the embedder probe.
nix develop --command bash -c '
  clang++ -std=c++17 -O0 -g engine_lifecycle_probe.cc -o /tmp/alice-probe/bundle/probe \
    -I linux/flutter/ephemeral \
    $(pkg-config --cflags --libs gtk+-3.0) \
    linux/flutter/ephemeral/libflutter_linux_gtk.so \
    -Wl,-rpath,'"$PWD"'/linux/flutter/ephemeral'

# 4. Nested headless compositor.
mkdir -p /tmp/alice-probe/run && chmod 700 /tmp/alice-probe/run
XDG_RUNTIME_DIR=/tmp/alice-probe/run WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 \
  WLR_RENDERER=pixman sway -d -c sway_headless.conf &   # record the PID: $SWAY_PID
sleep 5
export XDG_RUNTIME_DIR=/tmp/alice-probe/run
export WAYLAND_DISPLAY=wayland-1
export SWAYSOCK=/tmp/alice-probe/run/sway-ipc.*.sock

# 5. Run the probe (and later kill only $SWAY_PID).
GDK_BACKEND=wayland FLUTTER_LINUX_RENDERER=software /tmp/alice-probe/bundle/probe
```

For the runner runs, build the application (`flutter build linux --debug` or
`nix build`), copy its bundle to a scratch directory, replace
`data/flutter_assets` with the `runner_lifecycle_probe` bundle, and run under
`nix develop --command env XDG_RUNTIME_DIR=... WAYLAND_DISPLAY=wayland-1
GDK_BACKEND=wayland FLUTTER_LINUX_RENDERER=software PROBE_VALID_GENERATION=1
PROBE_STALE_GENERATION=1 PROBE_QUIT_AFTER_MS=22000 ./alicebar`, while a shell
loop issues `swaymsg output <name> disable|enable` and `swaymsg create_output`
against the isolated `SWAYSOCK`.

## Why the software renderer

The headless compositor has no GPU. Renderer choice does not affect view
lifecycle. For the full packaged app under the headless compositor, OpenGL
context creation fails, so frames are not presented, but the engine, Dart
isolate, Rust services, and topology handling all run — which is what these
runs validate.

## Automated harness

`test/lifecycle/run_headless_lifecycle.sh <probe-bundle-dir>` automates the two
runner scenarios above (multi-output churn with panel retirement + stale request
rejection, and zero-output startup/return/shutdown). It creates its own private
`XDG_RUNTIME_DIR`, `WAYLAND_DISPLAY` and `SWAYSOCK`, tracks the compositor PID,
and only signals processes it started. Run it inside `nix develop` so the debug
runner can find ALSA/DBus/GTK libraries.
