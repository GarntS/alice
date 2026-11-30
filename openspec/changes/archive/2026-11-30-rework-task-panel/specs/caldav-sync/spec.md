## ADDED Requirements

### Requirement: Conflict-safe task field mutation
Alice SHALL edit existing task titles, priorities, and due dates by patching lossless VTODO resources with current ETag protection, preserving unrelated data and applying the same transport and credential safeguards as completion writes.

#### Scenario: Title is changed
- **WHEN** a nonblank replacement title is requested
- **THEN** Alice SHALL update the targeted VTODO's SUMMARY using valid iCalendar text escaping and folding
- **AND** Alice SHALL reject blank titles without writing a resource

#### Scenario: Priority is changed
- **WHEN** a new five-level priority is requested
- **THEN** Alice SHALL write PRIORITY 1 for Do Now, 2 for Urgent, 3 for High, 5 for Medium, or 9 for Low
- **AND** Alice SHALL leave the existing raw priority untouched when no priority change was requested

#### Scenario: Field patch is built
- **WHEN** Alice builds a field mutation
- **THEN** Alice SHALL change only the requested properties on the targeted VTODO
- **AND** Alice SHALL preserve UID, completion fields, descriptions, unrelated dates, recurrence, alarms, categories, relationships, unknown properties, timezone components, and unrelated sibling components
- **AND** Alice SHALL NOT regenerate the whole resource from its normalized UI model

#### Scenario: Detached exception precedes its recurrence master
- **WHEN** a resource contains detached VTODO exceptions and exactly one VTODO without RECURRENCE-ID
- **THEN** Alice SHALL normalize and mutate that unique recurrence master regardless of component order
- **AND** completion and field edits SHALL preserve detached exceptions unchanged
- **AND** Alice SHALL reject resources containing VTODOs without a unique master

#### Scenario: Field mutation conflicts once
- **WHEN** a PUT guarded by If-Match returns a precondition failure
- **THEN** Alice SHALL refetch the latest resource, reapply only the requested field edits, and retry once with the latest ETag
- **AND** unrelated concurrent server edits SHALL be preserved

#### Scenario: Field mutation fails
- **WHEN** validation, transport, write, or the single conflict retry fails
- **THEN** Alice SHALL return a redacted action error
- **AND** Alice SHALL NOT publish the requested value as a confirmed cached mutation

#### Scenario: Field mutation succeeds
- **WHEN** the server accepts the write
- **THEN** Alice SHALL reconcile the authoritative returned or refetched resource
- **AND** Alice SHALL persist the confirmed resource and emit a task snapshot trigger

#### Scenario: Task writes overlap
- **WHEN** completion or field mutations target the same resource concurrently
- **THEN** Alice SHALL serialize their application against the latest known resource so that changes to different fields do not overwrite each other

### Requirement: Due-date mutation preserves time semantics
Alice SHALL interpret requested due dates as machine-local calendar dates, preserve existing due time and timezone semantics when present, and create date-only due values for undated tasks.

#### Scenario: Date-only task is moved
- **WHEN** a date change targets a VTODO with a DATE due value
- **THEN** Alice SHALL replace its due calendar date and retain DATE representation

#### Scenario: Timed task is moved
- **WHEN** a date change targets a VTODO with a UTC, TZID, or floating DATE-TIME due value
- **THEN** Alice SHALL preserve its clock time in its original timezone or floating representation
- **AND** Alice SHALL choose the represented calendar day so that the resulting normalized machine-local due date equals the requested date
- **AND** Alice SHALL preserve the timezone representation rather than converting the task to date-only

#### Scenario: Task has no due date
- **WHEN** a due date is assigned to an undated VTODO
- **THEN** Alice SHALL add a DATE due value for the selected calendar date

#### Scenario: Date cannot be preserved safely
- **WHEN** preserving the original time semantics cannot produce a valid due value on the requested local day, including an invalid timezone transition or incompatible existing DTSTART type or ordering
- **THEN** Alice SHALL fail that task's edit with a redacted actionable error
- **AND** Alice SHALL NOT silently shift its time, alter DTSTART, or write an invalid date combination

#### Scenario: Recurring task date is changed
- **WHEN** a date change targets a recurring VTODO resource
- **THEN** Alice SHALL edit only that resource's targeted due property
- **AND** Alice SHALL preserve recurrence rules and detached exceptions without generating or rescheduling individual occurrences
