# Design

## Context

See proposal.md for motivation. `_AliceCalendarState._buildMonthRows` in `lib/widgets/panels/clock_panel.dart` subtracts a duration from local month-start midnight, then adds multiples of 24 hours to build 42 cells. The headers are independently fixed to Sunday-first; Google settings do not participate.

The rendering test in `test/panels_rendering_test.dart` covers May 2026 and derives expectations with the same duration arithmetic. It neither crosses a DST transition nor independently checks date uniqueness or weekday columns.

## Goals / Non-Goals

**Goals:** Keep the correction local to grid construction, preserve local-date values consumed by selection and event lookup, and make regression coverage independent of elapsed-time assumptions.

**Non-Goals:** Changing event timestamp conversion, world clocks, week-start configuration, public widget APIs, or introducing a general date abstraction or timezone dependency.

## Decisions

### Construct each cell from local calendar components

Retain the Sunday-first offset `monthStart.weekday % 7`. For cell index 0 through 41, construct a local `DateTime` from the displayed year, month, and day `1 - offset + index`. Dart's component normalization handles adjacent months, leap days, and year boundaries. Partition the resulting dates into six rows as before.

This removes both duration subtraction at the start and duration addition for subsequent cells. Construct each date independently, rather than incrementing timestamps from an anchor.

Alternatives rejected:
- UTC grid values: avoids duration drift but changes representation at selection/event boundaries and risks unintended local-date conversions.
- Offset compensation: adds unnecessary timezone-sensitive branches and still treats civil dates as elapsed time.
- A date/time package or public date model: disproportionate to this isolated calculation.

### Keep consumers unchanged

Continue passing local calendar dates to day cells and callbacks. Keep date keys, selected/today comparisons, indicators, navigation state, and callback cadence unchanged. Audit nearby calendar arithmetic for the same pattern; unrelated event-window or timestamp semantics remain outside this fix. If the audit reveals a separate behavioral bug, record it separately rather than expanding scope silently.

### Validate observable dates under explicit process timezones

Exercise widget rendering using a process started with `TZ=America/New_York`, and repeat the focused suite with `TZ=UTC`. Do not mutate timezone settings inside a running test process: runtime timezone caching could make results unreliable. Confirm the DST run sees differing local offsets in January and July 2026, so missing timezone data cannot silently turn the regression into a UTC-only test.

Cover November 2026 (fall-back), March 2026 (spring-forward), January 2026 (year boundary), and February 2028 (leap day). November is the primary reproduction: the previous calculation produces November 1 twice and places November 29 under Monday. Spring-forward may not visibly fail with the old arithmetic, but protects the invariant across the opposite offset transition.

Assert 42 unique date keys, exact boundary anchors, and weekday-column agreement. Build expected date sequences using calendar components or explicit fixtures, never duration addition. Assert selection returns the intended local date across fall-back; retain existing navigation, decoration, and indicator coverage.

Document reproducible timezone-specific commands alongside the tests or in existing test documentation. Use `nix develop --command ...` when required by this NixOS environment; ensure TZ reaches the Flutter test process.

## Risks / Trade-offs

- [UTC-only test execution misses the original bug] → Require both timezone runs and verify the DST timezone's offsets in its regression invocation.
- [Test expectations reproduce the production mistake] → Use independent anchors, uniqueness checks, and weekday-column assertions in addition to component-based expectations.
- [Timezone rules can include unusual midnight transitions or skipped civil dates] → This change targets DST date duplication and alignment in ordinary supported local calendar dates; it does not introduce a policy for historically nonexistent civil dates or assume every date has a representable midnight.
- [Broader calendar refactoring obscures a small fix] → Keep production edits limited to grid generation unless a directly necessary correction is demonstrated.

## Migration Plan

No configuration or data migration is needed. Deploy with the normal application update. Rollback is a code revert; no persisted date representation changes.
