# Design

## Context

See proposal.md for motivation. `lib/widgets/panels/task_panel_model.dart` currently creates a separate section for every due date, including overdue dates. `task_row.dart` is a stateless borderless row with a checkbox and read-only title/metadata. `task_panel.dart` owns optimistic completion overrides, pending flags, local midnight rollover, and action errors.

Rust retains lossless iCalendar resources and exposes normalized date-only task data. `native/alice_platform/src/caldav/protocol.rs` supports completion PUTs with If-Match, one conflict refetch/retry, and authoritative response/refetch reconciliation. Title, priority, and due-date editing must extend this path through service/action dispatch and generated Dart bridge bindings.

## Goals / Non-Goals

**Goals:**
- Preserve existing panel density, typography, summary, date headers, completion behavior, and cache/error safeguards.
- Keep mutation intent field-scoped so a conflict retry preserves other server changes.
- Keep UI date selection independent from native lossless date/time representation.
- Make partial bulk success and failed title drafts understandable without treating unconfirmed edits as authoritative.

**Non-Goals:**
- New configuration, task creation/deletion, date clearing, source-collection editing, due-time editing, offline mutation queues, recurrence expansion, or occurrence-level editing.
- Whole-resource serialization from normalized task data or all-or-nothing bulk transactions.

## Decisions

### 1. Consolidate overdue tasks in the presentation model

Collect active tasks with normalized due dates before local today into one section with no section date. Sort with the existing priority/title/resource tie-breakers; keep today's and future date groups unchanged. Render its literal `Overdue` header separately from date headers. Existing rollover recomputes membership and counts.

Alternative: retain date subgroups inside Overdue. Rejected because it retains the fragmentation the user wants removed.

### 2. Use a controlled custom expandable row

Preserve the existing row's checkbox, title, priority, and collection arrangement. Add an expansion affordance and reveal the due date inline on the priority/collection metadata line when expanded, preserving row height. Reserve title-pencil space to avoid rewrapping titles when editing affordances appear; use compact metadata with ellipsis where necessary. Use existing priority-color mapping for checkbox borders. Retain completed-row muting while keeping the priority color identifiable.

Store the expanded task identity and title drafts at panel scope, not solely in section-local widget state: regrouping can recreate row widgets. Exactly one identity is expanded. A chevron toggles expansion; a collapsed title/metadata area expands; unused space in an expanded row collapses it. Small pencil icons next to title, priority, and due date share their field's edit target; expanded field controls edit without toggling or completing the task. Keyboard activation and semantics distinguish checkbox, expansion, and editors. Remove expansion if its task disappears; discard panel-local drafts when the panel closes.

Alternative: stock ExpansionTile. A custom row gives tighter control over current spacing, checkbox alignment, nested hit targets, and borderless styling without overriding several default tile behaviors.

### 3. Commit individual field edits, retaining failed title drafts

Clicking an expanded title enters a borderless text field matching its display typography and wrapping, without underlines or extra vertical padding. Focus loss or Enter submits a changed nonblank value; Escape restores the previous value without submission. Blank input remains a draft with validation. Changing expanded tasks commits the previous title through normal focus-loss handling. Priority and calendar selections submit immediately; cancellation or unchanged values do nothing.

Use authoritative snapshots for field values and regrouping after confirmed saves rather than introducing a second optimistic overlay for all editable properties. Keep the existing optimistic completion behavior. Pending feedback belongs to the affected task; failed title text remains available for correction/retry. A delayed snapshot must not overwrite an active draft.

Alternative: optimistic field regrouping. Deferred because moving an editor before validation or server acceptance adds avoidable rollback and focus complexity.

### 4. Introduce field-scoped native edit intent

Add a typed task edit request containing resource identity and optional title, priority, and selected local date. An absent field means unchanged; due-date removal is not representable. Keep completion actions compatible while sharing conflict-safe resource mutation machinery where practical. Regenerate bridge bindings using the project's tooling rather than editing generated code manually.

Serialize completion and field writes per resource, including bulk work, and obtain the latest resource when each operation starts. Coordinate reconciliation with synchronization so an older snapshot cannot replace a newer confirmed mutation. Do not hold a global UI lock across network calls. For an ETag conflict, refetch and rebuild only requested fields, once. Persist and publish authoritative returned/refetched resources as existing completion does.

Select the unique recurrence-master VTODO (the component without RECURRENCE-ID) for normalization, completion, and field edits, regardless of component order. Reject resources containing VTODOs without a unique master; preserve detached exceptions unchanged. Patch only targeted top-level VTODO properties, correctly removing folded continuations for replaced values. Escape and fold SUMMARY per iCalendar rules. Use explicit priority write values 1, 2, 3, 5, 9; preserve original raw values unless priority changes. Preserve alarms, siblings, unknown properties, recurrence, and timezone components byte-for-byte wherever untouched.

Alternative: separate independent full-resource serializers for each editor. Rejected because normalization is intentionally lossy and concurrent edits would risk dropping unrelated data.

### 5. Resolve date changes natively using the original property

The selected date is the desired normalized machine-local date. For DATE values, replace the date. For missing DUE, add a DATE property. For DATE-TIME values, preserve original wall-clock time and UTC/TZID/floating representation; choose the calendar day in that representation that normalizes to the selected local day. Do not blindly replace the lexical day, which can display as the wrong date across timezone boundaries.

Validate the resulting due value against existing DTSTART type and ordering without altering DTSTART. Reuse native timezone parsing/resolution, including retained timezone data where supported. Reject unresolvable zones, nonexistent wall times, or otherwise impossible/invalid results instead of silently shifting time. For ambiguous valid instants, retain the original offset where applicable; otherwise choose the earlier instant consistently, provided it yields the requested local day. After conflict refetch, apply the requested local date against the refreshed time semantics.

Alternative: convert every due value to DATE. Rejected by the user's requirement to retain existing times/timezones. A date-only UI cannot repair every incompatible calendar resource, so safe failures are preferable to data changes outside the request.

### 6. Bulk rescheduling is a bounded set of ordinary date edits

Capture local today and overdue active task identities at button activation. Disable duplicate bulk activation and display progress while processing a sequential queue using the same per-resource edit path. Ordinary edits to an affected task share its queue; do not permit competing controls to submit stale task-wide replacements. Recheck active/overdue eligibility against latest known task state before each queued bulk write; skip tasks no longer eligible. Do not include newly overdue arrivals until a subsequent click.

Successful responses update snapshots and move rows to Today. Continue after individual failures. Report succeeded, failed, and, when relevant, skipped counts; retain failed rows at their authoritative dates. Do not roll back successful writes. Hide the section/button when empty; ordinary field saves are not themselves bulk operations.

Alternative: one atomic batch. CalDAV does not provide a cross-resource atomic update here; pretending otherwise would misrepresent partial writes.

## Risks / Trade-offs

- [Timezone/date boundary complexity] → Cover UTC, TZID, floating, DST gaps/overlaps, and machine-local day normalization with deterministic tests; fail safely where preservation is impossible.
- [Invalid existing DTSTART/DUE combination for selected date] → Validate before PUT and explain the failure without modifying unrelated dates.
- [Title focus loss while controls open or rows regroup] → Keep drafts and expansion in panel state, deduplicate commits, and test focus transitions and delayed snapshots.
- [Concurrent completion, edits, refresh, and bulk operations] → Serialize per-resource mutations and test authoritative cache reconciliation under interleaving.
- [Long bulk operations or partial success] → Sequential processing bounds requests, exposes progress, and reports per-operation outcomes without rollback.
- [Layer-shell popup routing] → Verify dropdown and calendar interaction in the actual panel environment, including dismissal, focus, and scroll clipping.

## Migration Plan

No persisted-cache schema or configuration migration is expected: raw resources already contain all edited properties. Ship native action changes and regenerated Flutter bindings together, then enable the new row interactions. Run Rust and Flutter regression suites and manually exercise popups under the layer-shell shell. Reverting the application change restores the old presentation; already confirmed CalDAV edits remain valid server data and are not undone on rollback.
