# Proposal

## Why

The task panel's compact layout works well, but separate overdue date blocks fragment attention and recovering overdue work requires external editing. Inline task editing and a single overdue section will make everyday task maintenance possible without leaving Alice.

## What Changes

- Consolidate active overdue tasks into one top-level `Overdue` section sorted by priority, title, and resource identity.
- Add an inline `Reschedule Overdue Tasks` button that moves overdue active tasks to today's local date and reports partial failures.
- Color checkbox outlines using the existing task priority palette.
- Allow one task row at a time to expand inline without adding inner card backgrounds or borders.
- Support title editing saved on focus loss, a five-priority dropdown, and a calendar due-date picker in expanded rows, including completed-today rows.
- Preserve existing due times/timezones when changing dates; allow assigning dates to undated tasks but not clearing dates.
- Extend native CalDAV mutations to patch title, priority, and due date with conflict protection and preservation of unrelated resource content.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `task-panel`: Consolidated overdue presentation, bulk rescheduling, priority-colored checkbox outlines, and expandable inline editors.
- `caldav-sync`: Conflict-safe field edits and date changes that preserve existing time semantics.

## Impact

- Flutter task grouping, row widgets, panel state, panel-host callbacks, and native action plumbing.
- Rust CalDAV iCalendar patching, protocol/service mutations, action dispatch, cache reconciliation, and generated Flutter bridge bindings.
- Existing task-panel and CalDAV tests need additions and updates for the new interactions, partial failures, concurrency, and timezone handling.
- No configuration changes or new dependencies are planned. Task creation, deletion, date clearing, and recurrence-instance editing are out of scope.
