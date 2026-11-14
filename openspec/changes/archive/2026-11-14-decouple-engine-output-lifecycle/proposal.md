## Why

Alice can exit normally when an output disappears during desktop sleep, leaving Sway's bar absent until configuration reload. The installed production build reproduced this on output disable/re-enable: a layer-surface close event caused exit status 0, whereas power-off/on alone survived; the exact natural suspend event sequence remains unverified.

## What Changes

- Own the Flutter engine, plugin registration, and platform channels at application scope rather than through a privileged root bar.
- Treat every output bar as an equivalent, disposable presentation and reconcile monitor additions/removals throughout the session.
- Keep Alice and its engine running with zero outputs; create fresh bar presentations when outputs return.
- Dismiss output-bound panels and invalidate stale view identities and anchors on removal.
- Validate Flutter's supported zero-view engine lifecycle before implementing the ownership refactor; revisit the design if unsupported rather than silently retaining a hidden root view.

## Capabilities

### New Capabilities

- `application-engine-lifecycle`: Session-owned engine and services survive removal of all output presentations and terminate on explicit application shutdown.

### Modified Capabilities

- `multi-monitor-bars`: Extend startup-only monitor coverage to dynamic topology, with safe view identity removal and re-publication.
- `layer-shell-windowing`: Dispose output-bound surfaces and transient UI safely on output removal and recreate bars on return.

## Impact

- C++ GTK runner: engine ownership, application hold/release, monitor reconciliation, bar/view registries, plugin/channel setup, and transient-window cleanup.
- Dart multi-view rendering and panel routing: dynamic view registration/removal and stale request handling.
- Native and Dart tests plus live Sway lifecycle regression coverage.
- No intended configuration or packaging changes; existing non-layer-shell fallback behavior remains supported. Flutter API/version constraints must be established during feasibility investigation.
