# Tasks

## 1. Lossless task field patching

- [x] 1.1 Add typed field-edit intent and SUMMARY/PRIORITY patching; verify Rust tests cover escaping, Unicode folding, blank-title rejection, all five priority mappings, unchanged raw priorities, and preservation of unrelated VTODO content and sibling components.
- [x] 1.2 Add DATE due-value replacement and assignment for undated tasks; verify tests cover unchanged unrelated dates, invalid input, and incompatible DTSTART type/order rejection without changing DTSTART.
- [x] 1.3 Add time-preserving DATE-TIME date changes; verify deterministic tests cover UTC, TZID, floating values, different machine-local dates, DST gaps/overlaps, unsupported zones, and normalization to the requested local day.
- [x] 1.4 Verify recurring-task edits preserve rules, exceptions, alarms, and timezone components with byte-preservation fixtures; document field-edit and due-date semantics in the relevant project CalDAV documentation.

## 2. Conflict-safe native edit actions

- [x] 2.1 Extend protocol/service mutations to accept field-scoped edits and reuse ETag-guarded writes; verify mock-server tests cover success, missing ETags, first-conflict retry preserving other server changes, second-conflict failure, and redacted transport errors.
- [x] 2.2 Serialize completion and edit requests per resource and coordinate cache reconciliation with refresh; verify interleaving tests retain successful changes to different fields and prevent stale sync data replacing newer writes.
- [x] 2.3 Wire edits through native action dispatch and regenerate Flutter bridge bindings using repository tooling; verify native compilation and Dart analysis accept the generated contract and completion actions remain compatible.
- [x] 2.4 Reconcile confirmed mutations into persistent cache and snapshots; verify service/cache tests cover authoritative response or refetch, snapshot publication, failed saves, restart persistence, and unchanged credential protections.

## 3. Grouping and expandable row presentation

- [x] 3.1 Consolidate overdue tasks into one date-less section; update model tests to verify priority/title/href ordering, omitted empty sections, unaffected future/undated/completed sections, and local midnight rollover.
- [x] 3.2 Render the literal Overdue header and priority-colored checkbox outlines while retaining existing layout; verify widget tests cover every priority and completed-row muting without changing checkbox completion behavior.
- [x] 3.3 Add panel-controlled single-task expansion, an explicit chevron, and due-date display; verify widget tests cover switching rows, keyboard/semantic targets, completed-today expansion, identity retention across regrouping, and task removal.

## 4. Inline field editors

- [x] 4.1 Wire edit callbacks through the panel host and implement title editing; verify widget tests cover focus-loss and Enter saves, deduplication, Escape cancellation, unchanged values, blank validation, retained failed drafts, and delayed snapshots.
- [x] 4.2 Add the five-priority dropdown and immediate save; verify widget tests cover option order, cancellation, save feedback, authoritative color updates, sorting, and failure handling.
- [x] 4.3 Add the calendar picker initialized to the existing local date or today; verify widget tests cover date assignment/change, cancellation, no clear action, no displayed time, and save failure feedback.
- [x] 4.4 Coordinate editor pending state with completion and expansion changes; verify widget tests cover focus transitions between editors, rapid successive edits, retained expansion after confirmed moves, and exclusively checkbox-driven completion.
- [x] 4.5 Update task-panel user documentation for expansion and field editing; verify the documented controls and limitations match the implemented interface.

## 5. Bulk overdue rescheduling

- [x] 5.1 Add the inline `Reschedule Overdue Tasks` button and bounded sequential edit orchestration using a captured local date and task set; verify tests exclude non-overdue/inactive tasks, block duplicate bulk submissions, and skip captured tasks no longer eligible.
- [x] 5.2 Add progress and partial-result feedback without rolling back successful writes; verify tests cover total success, total failure, mixed outcomes, skipped tasks, retrying remaining overdue tasks, section disappearance, and updated panel/bar counts.
- [x] 5.3 Verify overlapping bulk work, individual edits, completion, refresh, and midnight rollover with integration tests; document partial-success behavior and preserved due times in task-panel documentation.

## 6. Integration verification

- [x] 6.1 Run the relevant Rust tests, Flutter model/widget/registry tests, formatting checks, and static analysis using `nix develop --command` where needed; verify all pass and no existing completion/cache/security regressions remain.
- [x] 6.2 Exercise the panel in its layer-shell environment; verify dropdown/calendar positioning, dismissal, focus-loss saves, scroll clipping, keyboard operation, compact sizing, long task titles, and bulk feedback, recording results.
- [x] 6.3 Run `openspec validate rework-task-panel --strict` and review implementation against both delta specifications; verify every required scenario has passing automated coverage or recorded manual verification.
