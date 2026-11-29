# Spec Delta

## MODIFIED Requirements

### Requirement: Calendar date picker
Alice SHALL include a Sunday-first month-view calendar in the clock panel with six rows of seven consecutive, distinct local calendar dates aligned to their weekday columns, including across daylight-saving transitions, and selected-day, current-day, and event-indicator states. The current-day state SHALL be derived from the current local date when the calendar renders.

#### Scenario: Date is selected
- **WHEN** the user selects a day in the calendar
- **THEN** Alice SHALL update the selected date
- **AND** Alice SHALL fetch Google Calendar events for that date

#### Scenario: Month changes
- **WHEN** the displayed month changes
- **THEN** Alice SHALL render the six-week grid for that month
- **AND** Alice SHALL refresh event indicators for days in that month
- **AND** Alice SHALL invoke the month-change callback once for that navigation action

#### Scenario: Month begins after Sunday
- **WHEN** the first day of the displayed month is not Sunday
- **THEN** the first grid row SHALL begin with dates from the preceding month on the prior Sunday
- **AND** the grid SHALL contain exactly 42 consecutive dates

#### Scenario: Current local date changes
- **WHEN** the calendar renders after the current local date has changed
- **THEN** Alice SHALL derive the today highlight from the new current local date
- **AND** Alice SHALL NOT rely on a today value retained from widget initialization

#### Scenario: Daylight saving time ends during the displayed grid
- **GIVEN** the local timezone is America/New_York
- **WHEN** the user views November 2026
- **THEN** the grid SHALL contain 42 distinct consecutive dates from November 1 through December 12
- **AND** November 1 SHALL appear once in the Sunday column
- **AND** November 2 SHALL appear in the Monday column and November 29 in the Sunday column
- **AND** selecting November 29 SHALL select that local calendar date

#### Scenario: Daylight saving time begins during the displayed grid
- **GIVEN** the local timezone is America/New_York
- **WHEN** the user views March 2026
- **THEN** the grid SHALL contain 42 distinct consecutive dates from March 1 through April 11
- **AND** every date SHALL appear in its correct weekday column, including dates after the March 8 transition

#### Scenario: Grid crosses year and leap-day boundaries
- **WHEN** the user views January 2026 or February 2028
- **THEN** the grid SHALL contain 42 distinct consecutive dates aligned to their weekday columns
- **AND** January 2026's grid SHALL begin on December 28, 2025
- **AND** February 2028's grid SHALL contain February 29 exactly once in the Tuesday column

#### Scenario: Local timezone does not observe daylight saving time
- **GIVEN** the local timezone is UTC
- **WHEN** the user views a month
- **THEN** the grid SHALL contain 42 distinct consecutive dates aligned to their weekday columns
