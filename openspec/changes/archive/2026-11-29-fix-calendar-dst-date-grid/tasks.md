# Tasks

## 1. Correct and cover calendar-date generation

- [x] 1.1 Add a November 2026 widget regression under a process started with `TZ=America/New_York`; verify the process observes different January/July offsets and the pre-fix grid fails distinct-date or weekday-alignment assertions. Assert the November 1/2/29 columns and selection of November 29 returns the intended local date.
- [x] 1.2 Replace both grid-start duration subtraction and per-cell duration addition with independent local calendar-component construction in `lib/widgets/panels/clock_panel.dart`; verify the November regression passes and produces 42 distinct dates from November 1 through December 12.
- [x] 1.3 Replace duration-based expectations in the existing grid test and add March 2026, January 2026, and February 2028 coverage; verify 42 unique consecutive date keys, correct weekday columns, boundary anchors, and February 29's Tuesday position using independent assertions.
- [x] 1.4 Audit nearby calendar date arithmetic for the same elapsed-time assumption; verify grid construction no longer uses duration arithmetic and record any unrelated findings separately without expanding this fix.
- [x] 1.5 Document reproducible focused-test commands with `TZ=America/New_York` and `TZ=UTC`, including the timezone-offset guard and Nix development-shell wrapper where needed; verify both documented invocations pass.

## 2. Verify existing calendar integration behavior

- [x] 2.1 Run the panel rendering and clock-panel async-state suites with the corrected grid; verify navigation callback counts, selection/today decorations, event indicators, and selected-date event fetching remain unchanged.
- [x] 2.2 Run formatting checks and static analysis on affected Dart files; verify no new formatting or analysis errors are introduced and review the diff for unintended API, configuration, or Google integration changes.
