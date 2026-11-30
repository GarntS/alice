## MODIFIED Requirements

### Requirement: Date-grouped active task presentation
Alice SHALL present active overdue tasks in a single top-level `Overdue` block, followed by today's block, ascending future due-date blocks, and an undated block, with named colored priorities and collection source information.

#### Scenario: Overdue, today, and future tasks exist
- **WHEN** the task panel renders active dated tasks
- **THEN** Alice SHALL combine all tasks whose local due date precedes today into one `Overdue` block above today's block
- **AND** Alice SHALL render future date blocks after today's block in ascending date order
- **AND** each block, including Overdue, SHALL sort tasks by Do Now, Urgent, High, Medium, Low, case-insensitive title, and stable resource href
- **AND** Alice SHALL omit the Overdue block when it has no tasks

#### Scenario: Task has no due date
- **WHEN** an active task has no normalized due date
- **THEN** Alice SHALL render it in a `No due date` block after all active dated blocks
- **AND** the undated block SHALL sort by priority, title, and resource href

#### Scenario: Task row is rendered
- **WHEN** Alice renders an active task
- **THEN** the row SHALL show its light-outline checkbox, medium-weight title, named colored priority text, and smaller muted collection display name
- **AND** the checkbox outline SHALL use the task's priority color
- **AND** Alice SHALL distinguish title and metadata through typography, color, and spacing without an inner card background or border
- **AND** Do Now and Urgent SHALL use red, High SHALL use orange, Medium SHALL use green, and Low or unprioritized SHALL use blue
- **AND** priority SHALL NOT be conveyed by color alone

#### Scenario: Due header is rendered
- **WHEN** Alice renders a date block in the current year
- **THEN** Alice SHALL use a human date with no time and omit the year
- **AND** today's header SHALL use the form `Today - <day> <full month>`
- **AND** `Today -`, day numbers, and years SHALL use bold black text
- **AND** full month names SHALL use bold accent-colored text
- **AND** date headers SHALL use slightly larger type with compact spacing and include no calendar icon, card background, or border
- **AND** the date label and right-justified task count SHALL be vertically centered on the same line

#### Scenario: Due date is outside the current year
- **WHEN** Alice renders a date block whose date is outside the current year
- **THEN** Alice SHALL include its year
- **AND** Alice SHALL display no due time

### Requirement: Optimistic completion interaction
Alice SHALL move a checkbox-toggled task optimistically to its requested section, prevent duplicate mutation requests while pending, and reconcile the row with the server result.

#### Scenario: Active checkbox is selected
- **WHEN** the user checks an active task
- **THEN** Alice SHALL move it immediately to the `Completed today` section
- **AND** Alice SHALL mark its checkbox mutation pending
- **AND** Alice SHALL request completion through the native CalDAV action

#### Scenario: Completed checkbox is cleared
- **WHEN** the user unchecks a completed-today task
- **THEN** Alice SHALL move it immediately to its overdue, due-date, or undated active block
- **AND** Alice SHALL mark its checkbox mutation pending
- **AND** Alice SHALL request un-completion through the native CalDAV action

#### Scenario: Pending mutation succeeds
- **WHEN** the server confirms the requested completion state
- **THEN** Alice SHALL clear the pending indication
- **AND** Alice SHALL reconcile the row from the authoritative snapshot

#### Scenario: Pending mutation fails
- **WHEN** the native CalDAV action returns an error
- **THEN** Alice SHALL remove the optimistic override
- **AND** Alice SHALL restore the row to its prior snapshot-backed section
- **AND** Alice SHALL display a non-secret action error

#### Scenario: Non-checkbox task area is activated
- **WHEN** the user activates a task title, project label, date area, or row whitespace
- **THEN** Alice SHALL NOT complete or un-complete the task
- **AND** Alice SHALL allow expansion and field editing through the designated row and editor targets
- **AND** Alice SHALL NOT create, delete, or navigate to a task

## ADDED Requirements

### Requirement: Bulk overdue rescheduling
Alice SHALL offer `Reschedule Overdue Tasks` inline with the Overdue label whenever overdue active tasks exist, changing their due dates to the current machine-local date without changing completion state.

#### Scenario: User reschedules overdue tasks
- **WHEN** the user activates `Reschedule Overdue Tasks`
- **THEN** Alice SHALL capture today's date and the currently overdue active tasks for that operation
- **AND** Alice SHALL request a due-date change for each captured task without a confirmation dialog
- **AND** Alice SHALL prevent duplicate bulk submissions while the operation is pending
- **AND** Alice SHALL exclude undated, due-today, future, completed, and cancelled tasks

#### Scenario: Rescheduling finishes
- **WHEN** all requested changes succeed
- **THEN** Alice SHALL reconcile the tasks into Today and update task counts
- **AND** Alice SHALL remove the Overdue section and its button if no overdue tasks remain

#### Scenario: Some rescheduling changes fail
- **WHEN** only some requested due-date changes succeed
- **THEN** Alice SHALL retain successful changes without rolling them back
- **AND** failed tasks SHALL retain their authoritative due dates
- **AND** Alice SHALL display a non-secret summary identifying success and failure counts
- **AND** Alice SHALL allow retrying the remaining overdue tasks

### Requirement: Inline task expansion
Alice SHALL allow one visible task at a time to expand inline for editing while preserving the compact borderless row layout.

#### Scenario: User expands a task
- **WHEN** the user activates a collapsed task outside its checkbox
- **THEN** Alice SHALL expand that task and collapse any previously expanded task
- **AND** Alice SHALL expose editable title, priority, and due-date controls
- **AND** Alice SHALL provide an explicit expansion toggle that also collapses the task
- **AND** clicking unused space within an expanded row SHALL collapse that task without changing completion

#### Scenario: Expanded task moves between sections
- **WHEN** an edit changes the expanded task's sort position or section
- **THEN** Alice SHALL retain expansion for that same task while it remains visible

#### Scenario: Completed task is expanded
- **WHEN** the user expands a completed-today task
- **THEN** Alice SHALL allow the same field edits while retaining muted completed styling
- **AND** only its checkbox SHALL change its completion state

### Requirement: Inline task field editing
Alice SHALL support title, priority, and due-date edits in expanded tasks, show pending and failure feedback, and reconcile confirmed edits from authoritative task data.

#### Scenario: Editable fields are displayed
- **WHEN** a task is expanded
- **THEN** Alice SHALL display a small pencil icon beside its editable title, priority, and due date
- **AND** clicking a pencil SHALL activate its field editor without collapsing the task
- **AND** the due date SHALL appear inline with priority and collection metadata without changing the row height when editing controls are revealed
- **AND** editing affordances SHALL fade in and the expansion chevron SHALL rotate unless reduced motion is requested
- **AND** collapsed tasks SHALL NOT show these pencil icons

#### Scenario: Title is edited
- **WHEN** the user activates the expanded task title
- **THEN** Alice SHALL replace it with a borderless editable text field matching the displayed title's typography and wrapping without extra vertical padding or a layout jump
- **AND** Alice SHALL save a changed nonblank title on focus loss or Enter
- **AND** Escape SHALL cancel the current unsaved edit
- **AND** a blank title SHALL show validation feedback without submitting a mutation

#### Scenario: Priority is edited
- **WHEN** the user activates the expanded task priority
- **THEN** Alice SHALL offer Do Now, Urgent, High, Medium, and Low in a compact dropdown
- **AND** selecting a different priority SHALL save it and update the priority label and checkbox outline

#### Scenario: Due date is edited
- **WHEN** the user activates the expanded task's due-date label
- **THEN** Alice SHALL open a calendar picker initialized to the existing local due date or today if undated
- **AND** selecting a date SHALL save it while preserving an existing due time and timezone
- **AND** undated tasks SHALL display `No due date` and allow assigning a date
- **AND** the expanded date label SHALL be preceded by a calendar icon rather than a visible `Due` prefix
- **AND** its text size and color SHALL match the collection display name
- **AND** the editor SHALL offer no date-clearing action and display no due time

#### Scenario: Editor is cancelled or unchanged
- **WHEN** the user cancels the calendar or dropdown, or exits an unchanged title
- **THEN** Alice SHALL submit no field mutation

#### Scenario: Field save fails
- **WHEN** a field mutation fails
- **THEN** Alice SHALL show a non-secret error and retain authoritative task data
- **AND** Alice SHALL retain a failed title draft for correction or retry while the panel remains open

#### Scenario: Multiple edits target the same task
- **WHEN** field edits or completion changes are requested close together for one task
- **THEN** Alice SHALL prevent older writes from discarding newer successful changes to other fields
- **AND** Alice SHALL provide a visible pending indication while a save is in progress
