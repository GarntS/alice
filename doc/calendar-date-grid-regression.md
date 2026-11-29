# Calendar date-grid regression

Start a fresh Flutter test process for each timezone (do not change TZ inside a test):

```sh
TZ=America/New_York flutter test test/calendar_date_grid_test.dart
TZ=UTC flutter test test/calendar_date_grid_test.dart
```

On NixOS, if Flutter or its runtime libraries are unavailable, use:

```sh
nix develop --command env TZ=America/New_York flutter test test/calendar_date_grid_test.dart
nix develop --command env TZ=UTC flutter test test/calendar_date_grid_test.dart
```

The process-timezone test requires January/July 2026 offsets of -05:00/-04:00
for America/New_York (and zero for both in UTC), preventing missing timezone
data from silently bypassing DST coverage. The widget tests cover fall-back,
spring-forward, year boundaries, leap day, weekday alignment, and selection.
Before the fix, the New York November regression produced only 41 unique dates;
after the fix it produces 42 dates from November 1 through December 12.

## Nearby arithmetic audit

Month navigation and month-indicator fetching already construct calendar dates
from components. Grid generation now does likewise, with no duration arithmetic.
The remaining production durations are the five-second polling interval and UTC
world-clock offset conversion; neither advances local calendar dates.

Separate test-only findings (outside this fix): the today-decoration fixture in
`test/panels_rendering_test.dart` and next-day fixtures in
`test/clock_panel_async_state_test.dart` use 24-hour durations. These are not grid
generation, but could be made component-based in a separate test-hardening change.
No unrelated production calendar arithmetic bug was found in the clock panel.
