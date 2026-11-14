## Context

See proposal.md for motivation and reproduction evidence. The GTK runner currently creates the root engine using `fl_view_new(project)`, obtains the engine from `bar_fl_view` for panels and secondary bars, and samples monitors only at startup. Layer-shell windows respect compositor close requests. The application does not explicitly maintain a session lifetime independently of windows.

The local Flutter headers expose `fl_engine_new` and `fl_view_new_for_engine`, but those declarations alone do not establish graphical-engine startup or zero-view survival semantics.

## Feasibility Gate Result (pinned Flutter 3.47.0) — RESOLVED

**Outcome: the gate's literal lifecycle is not supported by the pinned embedder.** The design was revised to the supported model below, approved by the user, and implemented. Evidence and consequences are recorded here.

### API inventory (pinned environment)

Flutter 3.47.0 / Dart 3.13.0, engine revision `5f77625673`, embedder source from the Nix-provided SDK (`engine/src/flutter/shell/platform/linux`), prebuilt `linux/flutter/ephemeral/libflutter_linux_gtk.so`.

| API | Behavior relevant to this design |
| --- | --- |
| `fl_engine_new(project)` | Creates the engine object, binary messenger, keyboard/cursor/accessibility handlers, display monitor, and renderer config. It does **not** initialize or run the engine/Dart isolate. `fl_engine_new_headless()` is an alias with an identical body, not a distinct mode. |
| `fl_engine_start(engine, error)` | The only function that calls embedder `Initialize` + `RunInitialized`. Declared only in the private `fl_engine_private.h`; it is **not exported** by `libflutter_linux_gtk.so` (`objdump -T` shows 163 exported `fl_*` symbols, none of them `fl_engine_start`). Its only call site is `realize_cb` in `fl_view.cc`. |
| `fl_view_new(project)` | Creates the widget whose view ID is `kFlutterImplicitViewId` (`0`, `flutter/common/constants.h`), registers it as the implicit renderable, and creates its own engine. The engine starts on the first realize of this widget's renderer. |
| `fl_view_new_for_engine(engine)` / `fl_view_new_sized_to_content(engine)` | Allocate a new view ID from `next_view_id` (starts at `1`), register the renderable, and call embedder `AddView` asynchronously. They require an already-started graphical engine; they never start one. |
| `fl_view_get_id` / `fl_view_get_engine` | Report the assigned view ID (`0` for the implicit view) and the owning engine. |
| `FlView` dispose | Calls `fl_engine_remove_view(view_id)`, which first drops the engine's renderable mapping, then calls embedder `RemoveView` asynchronously. |
| Engine shutdown | No public teardown API. The engine is released when the process (and its `FlEngine` reference) goes away. |

Engine source documentation (`common/constants.h`) is explicit: the implicit view "is available throughout the lifetime of the shell. `Shell::AddView` or `RemoveView` must not be called for this view. Even when the window that shows the view is closed, the framework is unaware and might continue rendering into or operating this view." `PlatformDispatcher._removeView` in Dart also refuses the implicit view (`assert`/early return), and the embedder rejects removal with `kInvalidArguments`.

### Runtime evidence

Probe sources, reproduction steps, and the full transcript are in `evidence/` (`engine_lifecycle_probe.cc`, `probe_main.dart`, `engine_lifecycle_probe.log`). The probe ran in a nested headless Sway with a **debug** (assert-enabled) kernel built by `flutter build bundle --debug`, using the software renderer because the headless compositor has no GPU. The following was observed:

1. `fl_engine_new` alone produced an engine object with no view and no Dart execution; no public API could start it. (No zero-view/zero-output engine startup.)
2. Creating `fl_view_new` in a window started the engine (Dart `main`, `views=[0]`, first frame).
3. `fl_view_new_for_engine` added view `1` while view `0` was alive; it received its own first frame.
4. Destroying the window hosting view `1` produced `metrics-changed → views=[0]`; the engine and Dart heartbeat continued without restart.
5. Hiding the implicit view's window (zero mapped outputs) for ~9 s kept the engine, Dart isolate, timers, and metrics callbacks alive; re-showing it resumed rendering with the same session.
6. After the zero-output period, a fresh non-implicit view (`2`) was created, rebuilt by `onMetricsChanged`, and rendered its first frame — no engine or service restart.
7. Destroying the implicit view's window produced, from the embedder:
   `embedder.cc (2615): 'FlutterEngineRemoveView' returned 'kInvalidArguments'. Remove view info was invalid. The implicit view cannot be removed.` Dart still reported `views=[0, 2]` and kept heartbeating. The implicit view ID was left orphaned in the framework with no renderable attached.
8. After that, adding view `3` still worked and rendered, confirming the engine survives, but the phantom view `0` remains permanently unremovable.

### Consequences

- **A graphical engine cannot be started with no views and cannot be left with zero views.** Both parts of the gate that the design treats as mandatory are unsupported. There is no supported way to destroy the final presentation.
- **A session with zero outputs is supported only while the implicit view still exists.** Hiding the implicit view's host window (unmapped, not destroyed) preserves the engine, Dart session, timers, and services; this is the only way to survive a zero-output period.
- **Disposable presentations are supported for every non-implicit view.** Create/destroy/re-create with fresh IDs works at any point while the implicit view exists.
- **Class invariants that must not be violated:** never destroy the `FlView` returned by `fl_view_new`; never route rendering to it while it has no live host; never treat its ID as retired. Its host window is the one presentation that outlives output topology rather than being destroyed with it.
- **The rejected alternative is now a hard constraint, not a shortcut:** retaining a hidden root view is exactly what the embedder requires for a zero-output session. The design's assumption that it could be avoided does not hold.

### Decision

**Selected: option 1, using hide/show plus `gtk_layer_set_monitor` retargeting.** (Options retained below as the decision record.)

1. **Retain and rebind one immortal implicit-view presentation (selected).** Keep the implicit view in a single host window for the process lifetime; treat it as a normal bar while its output exists, hide it while there are no outputs, and rebind/re-show it on a returning output. Every other output gets fully disposable non-implicit views through the same reconciliation path. Application-scope engine ownership, session holds, topology reconciliation, stale-identity rejection, and transient retirement proceed as designed. The deviation is confined to the implicit view's host window: its *record* is retired and re-published, but its widget is never destroyed, so one bar accepts a new presentation generation instead of a new view ID.
2. **Keep the self-owning root view but fix lifecycle only (rejected: does not satisfy the capability specs).** Keep the current root-bar engine ownership and startup-only monitor enumeration, and limit work to preventing exit on output loss (application hold, ignore surface close, keep the hidden root). This does not deliver dynamic bars or identity publication and contradicts the capability specs, so it would require rescoping the change.
3. **Abandon the change as infeasible on the pinned embedder (rejected: the supported subset covers the reported failure).** Archive/close with the findings; the original output-removal exit bug remains.

### Layer-shell retarget verification (task 1.4)

`evidence/layer_shell_rebind_probe.cc` ran under the nested headless Sway with two outputs and verified the approved model before implementation:

1. The implicit view's window is a layer-shell bar on monitor A; a secondary layer-shell bar with a non-implicit view is created on monitor B.
2. Disabling monitor B removes it from GDK while both bars are mapped; the session stays alive and the secondary is retired.
3. Re-enabling monitor B and calling `gtk_layer_set_monitor` + resize on the still-mapped implicit host retargets it (allocation changes to the new output width) with no crash and no engine restart.
4. Retargeting back to monitor A while mapped works.
5. Hiding the host (zero mapped outputs), retargeting it while hidden, then showing it works; the engine continues.
6. A fresh secondary view created after the full churn renders its first frame.

The only diagnostics were software-renderer frame-size timeouts while the new surface settled (renderer-specific, not lifecycle). Conclusion: hide/show plus `gtk_layer_set_monitor` is sufficient; no widget reparenting is needed.

### Root cause confirmed and fixed

The original "exit status 0 on output removal" is the embedder's implicit view installing its own `GtkWidget::delete-event` handler that calls `System.requestAppExit`; the default Dart response is exit. Returning `TRUE` from an application handler is not enough because Flutter's handler runs independently and is connected first. The runner now detaches all `delete-event` handlers from the implicit host after its first realize and installs the bar close handler instead. A compositor close therefore becomes a representation retirement, never an application exit. The dismiss overlay and notification popup are app-owned overlays and no longer respect compositor close (`gtk_layer_set_respect_close(FALSE)`), so an output removal cannot destroy them and leave dangling pointers; panels are app-controlled transients dismissed explicitly before native destruction. GDK3 reports a newly configured output with zero geometry for a short period, so reconciliation retries briefly while an output is still unconfigured.

### Approved revision (user decision)

Option 1, using hide/show plus `gtk_layer_set_monitor` retargeting (no widget reparenting). The rest of this document is updated accordingly:

- Decision 1 now reads "application owns the engine; the implicit view is the session anchor".
- Decision 2 distinguishes the immortal implicit-view presentation from disposable secondary presentations.
- Bar identity becomes a monotonically increasing `generation` per presentation, published together with the view ID, so reused view IDs cannot route stale requests.
- The engine is started lazily on the first presentation; zero-output startup holds the application with no view until an output appears.

## Current View Discovery and Teardown Trace

Recorded before any ownership change (task 1.3).

### Native view inventory

- Root presentation: `fl_view_new(project)` → implicit view ID `0`; it owns the engine (`self->bar_fl_view` is also the engine handle used by panels/popups).
- Startup secondary bars: `fl_view_new_for_engine(fl_view_get_engine(root))` inside `create_main_window`, IDs allocated from `1` upward, one per non-primary monitor found in the startup enumeration.
- Panels (`ensure_panel`): one non-implicit view per `panel_id`, created lazily on the first `showPanel` and retained in `self->panels` until app dispose; the notifications panel view is destroyed/recreated when its requested size changes.
- Notification popup (`ensure_notification_popup`): one retained non-implicit view, positioned on the primary monitor, not tied to a source bar.
- Dismiss overlay: a plain GTK window with no Flutter view; app-wide, not per output.

### Discovery paths

1. `publish_bar_view_ids()` reads `fl_view_get_id()` for every entry in `self->bars` and calls the Rust FFI `alice_set_bar_view_ids`, which updates the retained `BAR_VIEW_IDS` snapshot and pushes a `BarViewLifecycle` event to the `watch_bar_view_lifecycle` sink. Subscribing also emits the retained snapshot immediately, so a late Dart subscription cannot miss the startup set.
2. Dart stores those IDs in `_barViewIds` and builds `_buildBar()` only for matching views; `_viewPanelMap[viewId]` selects a panel and `_notificationPopupViewId` selects the popup; every other view renders `SizedBox.shrink()`.
3. Dart rediscovers the concrete set of views from `platformDispatcher.views`; `onMetricsChanged` (fired by native view add/remove) triggers a rebuild, because `views` is not reactive on its own.
4. `PanelCommand` events carry `request_id`, `visible`, `panel_id`, and `view_id`. `applyPanelCommandToViewMap` drops commands whose `request_id` is not the controller's current request, clears the map on hide, and clears it before installing a new panel view.
5. `resolveTrayAnchor` maps `viewId → bar` via `bars_by_view_id`, or via a linear scan of `self->panels` whose `view_id` matches, then derives the monitor from `panel->source_bar`.

### Initialization order today

`activate` → layer-shell capability probe → `create_main_window`: root window and dismiss window; `fl_view_new(project)`; realize the root view (this is what starts the engine, so Dart `main` begins here); `fl_register_plugins(view)`; `setup_platform_channels(view)`; show; record the root bar; enumerate startup monitors and create secondary views; finally `publish_bar_view_ids`.

Dart can therefore begin running before `publish_bar_view_ids`; the retained-ID snapshot in Rust is what makes startup race-free. Conversely, panel commands and anchor resolution can arrive before any secondary bar exists, which is why the root bar must be registered before the first command is handled.

### Ordering hazards found in the current code

- `AliceBar* source_bar` is a raw pointer from panel records; retiring a bar without first clearing/destroying source-bound panels leaves a dangling pointer used by `update_panel_window_geometry` and `resolveTrayAnchor`.
- `bars_by_view_id` keys are `&bar->view_id` pointers with `g_int64_hash`/`g_int64_equal`; freeing a bar record without removing its hash entry leaves a dangling key.
- Panels are hidden, never destroyed, on normal close; the notifications panel destroys its window (and therefore its view) only in the size-change path, while the panel record survives with a stale `view_id`.
- There is no per-bar view teardown today: `bars_by_view_id`/`self->bars` entries and the GTK windows live until app dispose. `alice_application_dispose` drops the hash tables, the bar array, the platform channel, and the popup record but does not explicitly destroy windows or remove views; GTK disposes them afterwards, and `fl_view_dispose` performs the asynchronous engine view removal.
- `alice_bar_free` only frees the record, and `publish_bar_view_ids` dereferences `fl_view_get_id(bar->fl_view)`, so any retired bar still referenced by `self->bars` would be republished.

### Safe teardown order required by the refactor

1. Invalidate identity first: remove the record from `bars_by_view_id`, mark the presentation retired, and drop or replace the pointer in the published bar set before touching native objects, so no new `showPanel`/`resolveTrayAnchor` request can resolve to it.
2. Dismiss dependent transients while the source record is still valid: hide/destroy source-bound panels, hide the dismiss overlay if it belongs to that output, clear `current_panel_id`, cancel pending request IDs, notify Dart hide, and clear `panel->source_bar` (or destroy the panel record).
3. Disconnect GTK signal handlers that capture the record, then destroy the window. `fl_view_dispose` drops the engine's renderable mapping immediately and requests asynchronous `RemoveView`; the renderer/compositor may outlive the widget because the raster thread holds a reference. Do not reuse or re-destroy the view ID after this point.
4. Only then free the bar record and re-run publication with the remaining set.
5. For the implicit view (per the feasibility result): unmap and hide, never destroy; its record is retired and its ID stays published as non-bar (Dart renders nothing for it) until a new presentation generation is attached to it.
6. Explicit shutdown is separate: cancel pending reconciliation, retire all transients and presentations, release the application hold last, and let window/view/engine references drop in the dispose path.

## Goals / Non-Goals

**Goals:** Make engine ownership independent of presentation; converge to one bar per active output; tolerate event ordering and zero outputs without restarting session services.

**Non-Goals:** Sleep hooks, process supervision as the fix, compositor reconnection after complete Wayland connection loss, persistent monitor-specific UI customization, or redesign of non-layer-shell fallback window placement.

> **Revised:** the feasibility gate result above shows the pinned embedder *requires* a surviving implicit view. Preserving and rebinding that one host window is now part of the design (Decision 2); generic per-monitor window identity is otherwise unchanged.

## Decisions

### 1. Application owns the engine and session services

Store an explicit application-owned engine reference, created from the single `fl_view_new` implicit view. Register plugins and engine channels once per application session, before the first realize if possible. All bar and transient view creation uses that engine directly, never another bar's view. Maintain a `g_application_hold` for the shell session and release it only on explicit shutdown; zero windows must not imply quit.

Engine start is lazy: with no active outputs at startup there is no presentation to attach the implicit view to, so the session is held with no realized view and the engine starts (on implicit-view realize) when the first output appears. This is the only supported startup path; see the feasibility gate result.

Gate outcome: `fl_engine_start` is not exported, the engine only starts through the implicit view, and the embedder rejects removal of the implicit view. The implicit view is therefore the session anchor and must never be destroyed (Decision 2).

Alternatives rejected: automatic process restart loses session continuity and does not address partial multi-monitor failures; a permanently hidden keeper view decoupled from all real presentations (the approved model keeps the same view as a real, retargetable bar).

### 2. Output registry owns presentations; the implicit-view presentation is immortal

Subscribe to GDK monitor topology changes and reconcile the current monitor set on the GTK main context with coalescing (`g_idle_add`), so duplicate or rapid events cannot cause reentrant or duplicate creation. Initial enumeration follows the same creation path as later additions. Track owned monitor references (`g_object_ref`) while records exist; do not assume returning monitors preserve object identity or Flutter view IDs.

Each active monitor has exactly one bar record containing its window, view, monitor, and current routing identity (`view_id` + monotonic `generation`). Records fall into two categories:

- The **implicit-view record** uses the single host window that contains the immortal `fl_view_new` view. Its record can be retired and re-created, but its window and view are never destroyed: on retirement the window is hidden, and on the next assignment `gtk_layer_set_monitor` retargets it and it is shown again with a **new generation**. It is assigned deterministically to the first active monitor (primary if present, else display order 0).
- **Secondary records** own a window and a `fl_view_new_for_engine` view. They are fully disposable: retirement invalidates routing, dismisses transients, destroys the window (which asynchronously removes the view), and reconciliation creates a fresh view/window/generation for a still-active output.

Output removal invalidates routing before native destruction. Monitor notifications and surface-close callbacks must be idempotent and safe in either order; a close for a window that is no longer the current record is ignored. A closed surface is retired, not resurrected: the implicit host is re-shown (new generation) only if its output is still active, otherwise it stays hidden until reconciliation assigns it; secondary presentations are recreated for still-active outputs. Avoid synchronous recreation loops by coalescing reconciliation and validate against actual compositor close ordering.

Alternative rejected: monitor-name-based resurrection can accidentally reuse stale surfaces and anchors. Stable logical output names may aid logging, but do not confer presentation identity.

### 3. Publish topology as a changing set of identities

Publish `(view_id, generation)` pairs for the current bar set after every topology change. Dart keeps per-view presentation state keyed by view ID, drops it when the published generation disappears or changes, and renders newly registered views using shared session state. `showPanel` and `resolveTrayAnchor` carry the source generation; native routing rejects a request whose `(viewId, generation)` is not the current record. Requests carrying removed identities are rejected or ignored safely; they must not fall back to an unrelated monitor. Dart rebuilds on `onMetricsChanged` because `PlatformDispatcher.views` is not reactive on its own. Generation 0 is never published, so "absent" is unambiguous.

### 4. Transients are subordinate to their source presentation

On source retirement, dismiss its panel, dismiss overlay, and output-bound popups; invalidate anchors and pending callbacks before releasing native resources. Panels store a `(source_record, source_generation)` weak identity rather than a raw `AliceBar*`, and native geometry code re-resolves the source record each time. Notify Dart to clear source-specific open feedback. Unaffected output bars and session services remain alive. Reconnection never reopens a stale panel automatically.

### 5. Shutdown is distinct from topology loss

Explicit application shutdown cancels reconciliation and topology subscriptions, retires presentations/transients, releases channels/plugins/engine resources in a verified order, and releases the application hold. Preserve existing non-layer-shell behavior without adding an unconditional hold that makes fallback close actions ineffective.

## Risks / Trade-offs

- [Implicit view cannot be destroyed] → Immortal host window hidden/retargeted, never destroyed; explicit invariant in the bar record and tests.
- [Reused view ID routes a stale request] → Monotonic generation in every routing request and in published identities.
- [Layer-shell retarget misbehaves on an already-mapped surface] → Verified under headless Sway (task 1.4): retarget mapped, hidden, and re-shown forms all work; no reparenting needed.
- [Flutter's implicit view exits the app on compositor close] → Delete-event handlers are detached from the host after realize; bar closes become presentation retirements.
- [Transient windows destroyed by compositor close] → Dismiss overlay, popup, and panels stop respecting compositor close; removal is handled by explicit dismissal.
- [A newly enabled output reports zero geometry] → Coalesced reconciliation retries briefly until the monitor is configured.
- [Close and monitor-removal ordering varies] → Idempotent retirement, coalesced reconciliation, and tests for both orders and duplicates.
- [Late panel or view callbacks target freed records] → Invalidate identities before destruction and test stale-request paths.
- [Application hold leaks prevent exit] → Explicit shutdown coverage with zero and multiple outputs.
- [Natural suspend differs from output disable] → Test both; distinguish compositor output loss from GPU/context or connection failure in logs.

## Migration Plan

No user configuration migration is intended. Validate the feasibility gate first, then land ownership and topology changes with focused regressions. Verify existing packaging builds and GTK fallback behavior. Deploy through normal Alice package updates; rollback is the previous package, with the known output-removal limitation restored.

## Verification Results

Executed after implementation (all commands via `nix develop`):

- `flutter analyze`: no issues.
- `flutter test`: 153 tests pass, including identity publication, stale-panel
  backstop, generation-aware anchors, and channel payloads.
- `cargo test -p alice_platform --lib`: 187 tests pass, including presentation
  snapshot publication and non-positive-generation filtering.
- `cargo clippy -p alice_platform --lib`: clean.
- C++ topology test (`linux/runner/tests/alice_topology_test.cc`): all
  expectations pass (zero-output startup, 2→1→0→1→2, duplicate and reordered
  events, duplicate records, close on active output, unreused generations).
- `flutter build linux --debug` and `--release`: succeed.
- `nix build .#alicebar`: packaged build succeeds.
- `test/lifecycle/run_headless_lifecycle.sh`: passes both scenarios:
  - multi-output churn with an open panel, panel dismissal on source
    retirement, new generations on return, stale identity rejected, explicit
    shutdown with two outputs;
  - zero-output startup, output return, zero outputs again, stale panel request
    rejected, explicit shutdown with zero outputs.
- Packaged release build under headless Sway: survives output disable/re-enable,
  zero outputs, and a hot-plugged third output with fresh bars
  (`evidence/packaged_run_sway.log`).

Monitor power-off/on and natural suspend/resume require hardware and are covered
by the operator procedure and restoration safeguards in
`doc/display-lifecycle-regression.md`; per the user's decision, that documented
procedure completes task 5.4.
