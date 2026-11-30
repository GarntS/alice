# Proposal

## Why

Flutter task mutations coordinate bulk work by polling independently maintained pending flags every 10 ms, while task date rules are repeated across snapshot counts, grouping, summary counts, and bulk eligibility. Simplifying these two mechanisms reduces coordination and maintenance weight without changing task behavior or native interfaces.

## What Changes

- **Workstream A — Awaitable task operations:** Replace `TaskPanelState._pending`, `_editPending`, and the delayed polling loop with panel-owned operation tickets and awaitable idle transitions. Derive pending feedback from the same tickets; retain concurrent field edits, optimistic completion, failure handling, and captured bulk semantics.
- **Workstream B — Shared task dates:** Extract pure local-date parsing/classification and canonical formatting into `lib/task_dates.dart`. Reuse them in snapshot projections, task sections, panel summaries/bulk eligibility, and row date selection. Preserve current malformed/noncanonical-input behavior explicitly rather than tightening parsing during a refactor.
- Keep the two existing midnight timers, granular listenables, public constructors/callbacks, task identity convention, native mutation APIs, and wire formats unchanged.
- Validate each workstream independently and their interaction across pending operations, authoritative refreshes, midnight, failures, and disposal.
- User-selected packaging: **one combined change**, not two separate changes. No application implementation is part of proposal creation.

## Capabilities

### New Capabilities

None. This is an internal refactor, not a new user capability.

### Modified Capabilities

None. Existing `task-panel` and `snapshot-state` requirements remain the behavioral constraints. `.openspec.yaml` sets `skip_specs: true` as supported by the installed CLI; no artificial delta requirements are introduced merely to describe implementation details. Preservation and acceptance checks are specified in design.md and tasks.md.

## Impact

- Implementation: `lib/widgets/panels/task_panel.dart`, `task_panel_model.dart`, `task_row.dart`, and `lib/snapshot_state.dart`; new pure helpers `lib/task_operations.dart` and `lib/task_dates.dart`.
- Tests: existing task edit, grouping, panel, snapshot/count, bar, and rebuild-isolation suites; focused new helper tests and integrated regression cases.
- Verified unchanged call chain: `AliceApp._buildPanel` → `AlicePanelCard` → `TaskPanel` → `TaskEditCallback` / completion callback → `AlicePlatform` → generated native bindings.
- No new dependencies, public API changes, configuration, persisted-data migration, native edits, generated-code changes, or rendering redesign. Existing uncommitted work is the baseline and must not be reverted.
