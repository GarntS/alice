# Design

## Context

See proposal.md for motivation. This is one combined, behavior-preserving refactor with two workstreams and one integrated validation boundary. Existing `openspec/specs/task-panel/spec.md` and `openspec/specs/snapshot-state/spec.md` remain unchanged; `skip_specs: true` is intentional.

### Verified implementation and call-site map

| Location | Current symbols/data flow | Planned change |
| --- | --- | --- |
| `lib/widgets/panels/task_panel.dart` | `TaskPanelState._toggle`, `_edit`, `_editFromRow`, `_commitTitle`, `_rescheduleOverdue`, `_row`, `didUpdateWidget`, `dispose`; `_pending: Set<String>`, `_editPending: Map<String,int>` | Panel-owned operation tracker; pending predicates and bulk awaits share its tickets. Keep title drafts, optimistic completion, and bulk progress separate because they carry different semantics. |
| Same file | `_effectiveTasks`, `_latest`, `build`, `_dateOnly`, `_dateKey`, `_scheduleRollover`, `refreshLocalDate` | Shared pure date operations in summary and bulk eligibility; keep effective versus authoritative state ownership and timer lifecycle. |
| `lib/widgets/panels/task_panel_model.dart` | `buildTaskSections`, `_dateOnly`, `TaskSection`, `TaskSectionKind`, `compareActiveTasks`, `compareCompletedTasks` | Shared parsed-date relation for active grouping and local-day extraction for completion filtering; preserve signatures, sorting, immutable lists, and `SplayTreeMap`. |
| `lib/snapshot_state.dart` | `_recomputeTaskDateProjections`, `_scheduleLocalDateRollover`, `refreshTaskDateProjections`, `ingest` | Same pure classifier, O(n) unsorted counting, unchanged independent count notifiers and rollover timer. |
| `lib/widgets/panels/task_row.dart` | `_CalDavTaskRowState._pickDate`, `build` | Shared nullable parsing and canonical formatting; preserve picker bounds, initial date, display labels, and no-op checks. |
| `lib/widgets/panels/task_edit.dart` | `TaskEdit`, `TaskEditCallback`, `TaskTitleDraft` | Read-only contract: absent edit fields mean unchanged; panel-owned drafts survive regrouping. No changes needed. |
| `lib/app.dart`, `lib/widgets/panels/panel_host.dart`, `lib/alice_platform.dart` | `_buildPanel` → `AlicePanelCard` → `TaskPanel` → callbacks → `editCalDavTask` / `setCalDavTaskCompleted` | Verify compatibility; do not modify these adapters. |
| `lib/widgets/top_bar.dart` | `_TaskModuleBindings` consumes independent today/overdue/sync listenables | Verify rebuild isolation; do not change bindings. |
| `lib/rust_gen/caldav/models.dart` | `NormalizedTask`, `TaskResourceIdentity`, `TaskStatus` | Generated interface inspected only: local `YYYY-MM-DD` or null, UTC completion seconds, identity pair. Do not edit/regenerate. |

Verified tests include `test/task_edit_test.dart` (bulk overlap, failures, midnight, focus and reduced motion), `test/task_panel_test.dart` (completion/rollback, refresh, grouping and rollover), `test/task_panel_model_test.dart` (group ordering and comparators), `test/caldav_snapshot_state_test.dart` (independent counts and status changes), `test/task_panel_registry_test.dart` and `test/task_module_test.dart` (integration and bar contract), and `test/rebuild_isolation_test.dart` / `test/snapshot_state_test.dart` (granular state).

## Goals / Non-Goals

**Goals:**
- One truthful source of in-flight mutation membership; await completion rather than observe it on a timer.
- One pure date policy used by every verified task-date consumer, preserving boundary behavior.
- Keep small helpers independently testable without native initialization or a widget tree.
- Retain concurrency between unrelated tasks and currently supported overlapping field saves; no new queue.

**Non-Goals:**
- Native serialization, network/ETag policy, CalDAV persistence, credentials, retries, cancellation of submitted writes, or changes to task identity.
- Tightening date validation, fixing noncanonical input discrepancies, adding localization, changing completion timestamps, or unifying task/clock/weather date semantics.
- Replacing midnight timers, rebuilding all task consumers together, adding state-management packages, or redesigning row appearance/accessibility.
- Fixing other audit candidates, changing public widget constructors/callbacks, or moving title draft ownership into row widgets.

**Implementation file boundary:** Modify only the four existing implementation files in the first four substantive rows above (`task_panel.dart`, `task_panel_model.dart`, `snapshot_state.dart`, `task_row.dart`), add `lib/task_operations.dart` and `lib/task_dates.dart`, and add/adjust directly relevant Dart tests. All native code, generated bindings, manifests/locks, configuration, unrelated UI, application/platform adapters, existing capability specs, and project documentation are out of scope. Proposal creation itself writes only this OpenSpec directory.

## Decisions

### A. Awaitable tickets, not a scheduler

Add `lib/task_operations.dart`, using only `dart:async` and ordinary collections. Intended internal interface:

- `enum TaskOperationKind { completion, edit }`.
- `TaskOperationTicket begin(String href, TaskOperationKind kind)` records an identity-distinct ticket synchronously before invoking a callback.
- `void finish(TaskOperationTicket ticket)` removes exactly that ticket; it is idempotent.
- `bool isPending(String href)` and `bool isCompletionPending(String href)` query live membership rather than maintained counters.
- `Future<void> waitUntilIdle(String href)` resolves when the current task has no live tickets. It rechecks membership after each await so an operation added while waiting is not missed.
- `void detachCompletionForMissingTasks(Set<String> presentHrefs)` preserves the existing completion-only cleanup in `didUpdateWidget`; do not drop edit tickets just because a snapshot temporarily omits their row.
- `void dispose()` releases idle waiters and prevents further admission; this does not cancel native futures.

Store tickets per href with their kind; waiters observe an idleness/change completer. Every terminal membership change notifies waiters. Ticket removal/notification and rechecking must not have an asynchronous gap that loses a wakeup. Do not attach unhandled error-producing copies of callback futures: tickets signal completion without carrying the operation error. Existing `_toggle` / `_edit` try/catch paths retain error ownership.

`_toggle` retains its completion-only duplicate guard and optimistic override behavior. `_edit` admits overlapping saves as today. Both finish their exact ticket in `finally`, including failures. `_row.pending` queries the tracker. `_commitTitle` retains `draft.submitting` to deduplicate title commits; that is a draft invariant, not duplicate task-pending state. `_refreshPending` and `_bulkPending` remain independent action guards.

`_rescheduleOverdue` keeps its sequential captured list and calls `await operations.waitUntilIdle(href)`. Immediately after return, check `mounted`, resolve `_latest(href)`, recheck eligibility against the captured date, and synchronously register any bulk edit before the next await. A field-save failure releases its ticket and does not itself count as a failed bulk write; only the attempted bulk edit contributes to bulk failure totals. Preserve `WidgetsBinding.instance.endOfFrame` pacing and progress text; remove only the 10 ms polling delay.

Existing disappearance semantics matter: `didUpdateWidget` currently drops completion pending entries for absent hrefs, but not edit counts. Detach completion tickets for missing tasks, retaining old tickets as harmless identities for eventual `finally` cleanup; an old completion must never remove a later ticket. Continue to use `resourceHref` keys as the current UI does; changing to identity-pair keys or altering optimistic reconciliation is separate work.

On panel disposal, release tracker waiters; resumed bulk work checks `mounted` and submits nothing further. Callback futures already submitted may settle later and perform harmless idempotent tracker cleanup, never `setState` after disposal. No timeout, retry, global lock, or cancellation claim is introduced.

**Alternative rejected:** A per-resource UI queue would serialize saves that currently overlap and duplicate native mutation responsibilities. Retaining flag polling would keep timing-based coordination. The ticket helper introduces a small concept but replaces both pending representations and the polling protocol.

### B. Pure task-date functions with explicit compatibility

Add `lib/task_dates.dart`, with no widget or generated-model dependencies. Intended shapes:

- `DateTime taskLocalDay(DateTime value)` returns `DateTime(value.year, value.month, value.day)` without first calling `toLocal()`.
- `DateTime? parseTaskDueDate(String? value)` delegates to the current `DateTime.tryParse` behavior, returning null for null/unparseable input. Do not add a regex, stricter parser, timezone conversion, or overflow validation.
- `String formatTaskDateKey(DateTime value)` produces the current minimum-four-digit year and two-digit month/day string.
- `enum TaskDueRelation { undated, overdue, today, future }`.
- `TaskDueDate classifyTaskDueDate(String? value, {required DateTime today})`, whose result exposes `DateTime? day`, `TaskDueRelation relation`, and `bool matchesCanonicalToday`. `day` is extracted from the parsed value exactly as current consumers do; `matchesCanonicalToday` is the existing raw-string comparison against `formatTaskDateKey(taskLocalDay(today))`.

The extra canonical-match property is deliberate compatibility, not a second parser: the current panel summary checks raw string equality for today, while snapshot counts/sections parse dates. For canonical normalized data these agree. For parseable noncanonical input such as `2026-07-20T12:00:00`, the panel today summary currently does not count it while grouping and snapshot counts do. Preserve this boundary quirk explicitly; do not silently change it as part of extracting helpers. Document it and characterize it in tests. A later behavior change could remove this compatibility property, but is not authorized here.

Use `relation` for snapshot counts, active section placement, panel overdue counts, and bulk eligibility; use `matchesCanonicalToday` for the panel today summary. Existing callers retain their `TaskStatus.active` filtering. Cancelled and completed statuses must not be reinterpreted by a string/date helper. Keep active total as it is. Reuse `taskLocalDay` for completed-at-local comparison, retaining `completedAtLocal` injection and existing UTC-seconds-to-local conversion.

The row uses `parseTaskDueDate` for display and initial picker value and `formatTaskDateKey` for the selected date; the bulk edit uses that same formatter. Keep the row's fallback to today's local day, year 1..9999 picker bounds, no clearing action, and comparison to the original due string before submitting. Keep `formatShortTaskDate`, month names, section headers, sort comparators, and `TaskSection` interfaces unchanged.

**Alternative rejected:** Counting by building/sorting `TaskSection`s would couple the snapshot layer to widgets and increase algorithmic work. A new date dependency or timezone framework is unnecessary for this date-only presentation contract. Removing both rollover timers would change ownership and lifecycle for little demonstrated benefit.

### C. Data structures and expected workload

Task scale is not documented by the inspected code, so no measured throughput improvement is claimed. Dominant operations are operation registration/completion, href membership, waiting for one href to become idle, and linear task-date scans on changed snapshots/local-day transitions. A map of small ticket sets expresses overlapping ownership directly. Task section ordering remains a `SplayTreeMap`; no graph, cache, heap, persistent queue, or extra sorted representation is introduced. Existing UI-owned drafts and optimistic overrides remain because neither is derivable from operation membership alone.

### D. Integrated acceptance boundary

1. **Characterization before replacement:** Capture null, empty, unparseable, canonical, timestamp-shaped, overflowing-date, and explicit-offset strings in current consumers. Include leap day and year boundaries. For any unexpected Dart-version parsing result, compare old call-site logic and helper output under the same SDK; preserve the result rather than tightening validation. Record assertions, not secret-bearing diagnostic dumps.
2. **Operation helper tests:** Two overlapping edits retain pending state until both finish; a completion guard remains completion-specific; errors release tickets without unhandled async errors; new work admitted during a wait delays idleness; duplicate/late finishes cannot clear newer tickets; missing-row completion cleanup and disposal wake waiters without native cancellation.
3. **Integrated widget regression:** Start a bulk operation on captured overdue tasks, hold a later task's individual mutation with a `Completer`, refresh authoritative title/date/status, advance local day, then settle the mutation (success and failure variants). Assert no bulk write before idleness, captured target day retained, latest eligibility rechecked, new arrivals excluded, and success/failure/skipped feedback correct. Include disposal while waiting: no further edit callback and no post-disposal widget exception. The wait should progress by controlled future settlement and ordinary widget pumping, not by advancing an arbitrary 10 ms interval.
4. **Date consistency:** Canonical data produces equal snapshot counts, panel counts, and section/bulk classification for the same date and state. Count tests intentionally distinguish authoritative bar data from panel-only optimistic completion until a snapshot confirms it. Preserve noncanonical summary differences as described above.
5. **Isolation and UX:** Title drafts, focus loss/Enter/Escape, date-picker no-op behavior, failed-save feedback, reduced motion, immutable sections, priority/title/href ordering, and per-slice notification behavior remain covered by existing tests.

Commands for the implementation stage (not run while proposing):

```sh
flutter test test/task_operations_test.dart test/task_dates_test.dart \
  test/task_edit_test.dart test/task_panel_model_test.dart test/task_panel_test.dart \
  test/caldav_snapshot_state_test.dart test/task_module_test.dart \
  test/task_panel_registry_test.dart test/snapshot_state_test.dart \
  test/rebuild_isolation_test.dart
flutter test
flutter analyze --no-pub
rg -n '_pending|_editPending|Future<void>\.delayed|milliseconds: 10' lib/widgets/panels/task_panel.dart
rg -n 'DateTime\.tryParse|padLeft' lib/task_dates.dart lib/widgets/panels/task_panel.dart lib/widgets/panels/task_panel_model.dart lib/widgets/panels/task_row.dart lib/snapshot_state.dart
```

The first search must show no former pending fields or bulk polling delay (a no-match exit code is expected). The second is a review aid: direct task due-date parsing/serialization belongs only in the shared helper; unrelated last-sync formatting may still use `padLeft`. Use tests as the primary acceptance checks, not textual absence alone. On NixOS, use `nix develop --command <command>` if required tools/libraries are missing; do not install tools or overwrite a lockfile. Run tests only in an implementation environment that permits disposable build/cache effects and no live external services.

## Risks / Trade-offs

- [A ticket accidentally becomes a second mutable truth] → Derive pending predicates solely from tickets; retain only semantically distinct optimistic/draft/bulk state.
- [Missed wakeups or leaked error futures] → Synchronous registration, completion-only signals, recheck-after-await tests, and exact-ticket cleanup in finally.
- [Task removal/reappearance exposes stale ownership] → Preserve current missing-task cleanup boundary and test late completion against a newly registered ticket; do not expand into identity or optimistic-state fixes.
- [Date extraction changes timezone or parser permissiveness] → Preserve Dart parsing and component extraction exactly; characterize explicit offsets and noncanonical strings before switching callers.
- [Two helpers cost more concepts than expected] → Keep interfaces local and non-generic, with no event bus, scheduler, model-wide cache, or new dependency.
- [Existing tests/pre-existing edits fail independently] → Record the baseline and attributable failures; do not revert unrelated work or claim a passing suite that was not run.

## Migration Plan

No persisted formats, public APIs, dependencies, or native rollout changes. Baseline the current working tree, add characterization tests, implement/test A and B independently, then run the combined regression suite. Neither workstream depends on the other; land them as one user-requested change after integrated validation. Application rollback reverts only this refactor and leaves already submitted CalDAV writes valid and untouched.

## Open Questions

No blocking product decisions remain. Exact parser outputs depend on the implementation SDK and will be discovered by characterization tests using the existing expressions. Before implementation, repeat `rg` for `_pending`, `_editPending`, task due-date parsing/formatting, and `TaskPanel` call sites across handwritten `lib/` and tests; inspect newly found consumers rather than assuming this sampled audit is exhaustive. If that reveals a necessary public-interface, persistence, identity, dependency, or behavior change, stop for approval instead of broadening this refactor.
