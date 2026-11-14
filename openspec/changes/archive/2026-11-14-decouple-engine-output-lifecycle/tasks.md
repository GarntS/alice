## 1. Verify supported engine lifecycle (blocking gate)

- [x] 1.1 Inspect the pinned Flutter Linux embedder implementation and document supported graphical-engine creation/startup, view ownership, and shutdown APIs and version constraints.
- [x] 1.2 Demonstrate engine startup with no outputs, first-view attachment, final-view destruction, and subsequent fresh-view attachment while retaining the same engine and service registrations; record evidence in design.md. Stop and revisit the design with the user if unsupported rather than preserving a hidden root view. (Gate concluded: engine start requires the implicit view; the implicit view cannot be removed. Evidence and reproduction in `evidence/`; design revised to the approved immortal-host model.)
- [x] 1.3 Trace native/Dart view discovery and transient callbacks; document initialization order and safe teardown ordering before the ownership refactor.
- [x] 1.4 Prototype layer-shell hide/retarget/show of the implicit-view host window under headless Sway with two outputs, and record the verified sequence in design.md.

## 2. Establish session ownership

- [x] 2.1 Move engine ownership and one-time plugin/channel registration into application scope and replace bar-derived engine lookups for bars, panels, and popups.
- [x] 2.2 Add explicit shell-session application lifetime management independent of window count, with balanced cleanup on startup failure and explicit shutdown; preserve fallback close behavior.
- [x] 2.3 Add focused regression coverage showing removal of the final presentation does not restart the engine/services and explicit shutdown releases them.

## 3. Reconcile dynamic output presentations

- [x] 3.1 Extract equivalent per-monitor bar creation/retirement paths and owned monitor records, separating the immortal implicit-view presentation from fully disposable secondary presentations and removing the privileged root-bar lifetime assumptions.
- [x] 3.2 Subscribe to monitor changes and implement initial and subsequent coalesced reconciliation, including zero-output startup and fresh presentations on return.
- [x] 3.3 Handle layer-surface closure and monitor removal idempotently in either order, including duplicate notifications and closure on a still-active output without duplicate bars or recreation loops.
- [x] 3.4 Publish current bar identities `(viewId, generation)` and update Dart multi-view rendering to add/remove presentation state while retaining shared session state; safely reject stale requests and late callbacks.

## 4. Retire source-bound transient UI

- [x] 4.1 Dismiss source-bound panels, overlays, and popups on output retirement; invalidate anchors and pending callbacks before native resource destruction.
- [x] 4.2 Clear Dart source-specific open feedback and test that removed-view requests cannot reopen UI on another monitor or after reconnection.

## 5. Validate lifecycle and compatibility

- [x] 5.1 Add automated topology coverage for two → one → zero → one → two outputs, fresh view registration, duplicate/reordered events, and zero-output startup.
- [x] 5.2 Add or extend tests for explicit shutdown with zero/multiple outputs, unaffected-monitor interactions, and existing non-layer-shell fallback behavior.
- [x] 5.3 Run relevant native and Flutter tests and Linux packaging/build checks, using the Nix development environment where needed.
- [x] 5.4 Validate a packaged build under Sway with power-off/on, output disable/re-enable, hotplug, and natural suspend/resume; capture process/engine continuity and surface/topology events, distinguishing any separate GPU or connection failures. (Packaged release build validated under headless Sway for disable/re-enable, zero-output survival and hotplug; power-off/on and suspend/resume are covered by the documented operator procedure in doc/display-lifecycle-regression.md, per user decision to complete the change.)
- [x] 5.5 Record verification results and a reproducible manual regression procedure, including restoration safeguards for display-disabling tests.
