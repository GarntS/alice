# Proposal

## Why

The calendar grid advances local timestamps by fixed 24-hour durations, which can duplicate a date and shift subsequent dates into the wrong weekday columns when daylight saving time ends. Calendar dates must remain consecutive and correctly aligned regardless of local UTC-offset changes.

## What Changes

- Generate all 42 calendar cells using calendar-date components rather than elapsed-time arithmetic, including the preceding-month start offset.
- Make the date picker's existing consecutive-date contract explicit across daylight-saving transitions.
- Add timezone-controlled regression coverage for fall-back and spring-forward months, date uniqueness, weekday alignment, and month/year boundaries.
- Preserve Sunday-first layout, navigation callbacks, selection, today highlighting, and event indicators. Google Calendar week-start settings and configurable week starts are out of scope.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `clock-world-clock-calendar`: Require the month grid to contain consecutive, distinct local calendar dates aligned to weekday columns across daylight-saving transitions.

## Impact

- `lib/widgets/panels/clock_panel.dart`: month-grid date generation.
- `test/panels_rendering_test.dart` and, if useful, a focused calendar regression test file: independent date expectations and DST/boundary coverage.
- Test execution must include a known DST-observing timezone and UTC. No production dependencies, API changes, Google integration changes, or configuration changes are required.
