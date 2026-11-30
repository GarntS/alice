# Task-panel edit regression record

## Automated verification

Run from the repository with `nix develop --command`:

- `cargo test --manifest-path native/Cargo.toml -p alice_platform`
- `flutter test`
- `flutter analyze`
- `cargo fmt --manifest-path native/Cargo.toml --all -- --check`
- `dart format --output=none --set-exit-if-changed` on the changed Dart sources/tests
- `flutter build linux --debug`
- `openspec validate rework-task-panel --strict`

Final results: **197 Rust tests passed; 177 Flutter tests passed; static analysis, scoped Dart formatting, Rust formatting, Linux debug build, and strict OpenSpec validation passed.** A repository-wide Dart format check also reports a pre-existing formatting difference in the untouched `test/weather_panel_visual_test.dart`; changed files pass without modifying that unrelated test.

Scenario coverage:

| Area | Coverage |
| --- | --- |
| Single Overdue section, deterministic sorting, empty groups, dates and rollover | `task_panel_model_test.dart`, `task_panel_test.dart` |
| Priority outlines, muted completion, checkbox-only completion and rollback | `task_edit_test.dart`, `task_panel_test.dart` |
| One expanded identity, completed rows, regrouping/removal, keyboard target, long titles, whitespace collapse, pencil targets, size/fade transitions and reduced motion | `task_edit_test.dart` |
| Title focus loss/Enter deduplication, Escape, unchanged/blank input, retained failed drafts, delayed snapshots | `task_edit_test.dart` |
| Ordered compact priority menu (30px items), unchanged/cancelled selections, keyboard activation, authoritative colors, failures | `task_edit_test.dart` |
| Calendar initialization, date assignment/change, unchanged/cancelled selection, no clearing/time, failures | `task_edit_test.dart` |
| Bulk bounded capture, pending guard, exclusions, skips, arrivals, success/failure/mixed results, retry | `task_edit_test.dart` |
| Overlapping edits, completion, refresh and midnight | `task_edit_test.dart`, `caldav::service::mutation_tests` |
| Escaping/folding, raw priorities, unchanged content, DATE/DTSTART validation | `caldav::field_tests`, `caldav::ical::tests` |
| UTC/TZID/floating date changes across local-day boundaries, DST gaps/overlaps, unsupported zones | `caldav::ical::tests::due_edits_preserve_time_and_normalize_requested_day` |
| Recurrence master after exception; byte-preserved exceptions, alarms, timezone and sibling components | `caldav::ical::tests` |
| ETags, conflict retry, authoritative body/refetch, failed writes/persistence, restart cache and snapshot trigger | `caldav::service::mutation_tests`, `caldav::protocol::tests` |
| Credential and transport protections | Existing CalDAV client/config/cache tests plus mutation tests |
| Panel registration and bar counts | `task_panel_registry_test.dart`, `task_module_test.dart`, layer-shell check below |

TZID and floating iCalendar strings cannot encode a DST fold bit. When a later overlap offset cannot survive serialization, Alice uses the earlier instant and validates DTSTART against that actual represented instant; it never validates against an unrepresentable later instant.

## Layer-shell verification — 2026-11-29 (machine-local date)

Exercised the debug Linux application in an **isolated headless Sway session**, output 1280×1000, scale 1, software Mesa rendering. This used the real gtk-layer-shell runner and Flutter panel, not a widget-test rendering. Separate D-Bus, configuration/cache directories under `/tmp/alice-task-check`, and a localhost-only fixture CalDAV server kept the user's running desktop, account, and cached tasks untouched. The fixture contained 16 tasks, two overdue dates, multiple priorities, a long title, and enough future tasks to scroll. One overdue resource deliberately returned HTTP 500; the other accepted ETag-guarded writes and returned the authoritative calendar body.

Results:

- **Pass:** one compact Overdue header with inline reschedule control, right-aligned counts, colored checkbox outlines, borderless rows, and wrapped long title.
- **Pass:** one chevron-expanded row at a time, due-date display, priority popup correctly anchored to the label.
- **Pass:** bottom-of-list priority popup repositions inside the panel surface instead of being clipped by the task scroll viewport; list content clips above the fixed footer.
- **Pass:** calendar stays inside the 380×800 panel, with visible date header, month navigation, calendar grid, Cancel and OK controls. No time or clear action is shown.
- **Pass:** Escape dismisses the calendar, keyboard-driven priority selection writes successfully, title text entry and Enter save successfully, and switching expanded rows commits a title on focus loss.
- **Pass:** actual server resource contains the saved title (`Keyboard Enter title`), updated priority, and unchanged unrelated fields.
- **Pass:** mixed bulk result displays `1 succeeded, 1 failed`; the successful task moves into Today, the failed task remains Overdue, panel and bar counts change from 1 Today / 2 Overdue to 2 Today / 1 Overdue. Expansion remains on the failed task.
- **Pass:** no Flutter layout/overflow exceptions in the application log during these checks.

The check found and fixed two integration issues: task surfaces previously used keyboard mode NONE, and the calendar's built-in Material navigation icons had no bundled icon font. Task surfaces now use ON_DEMAND keyboard focus (without changing other panels), and the Material icon font is included. The corrected application was rebuilt and re-exercised.

Screenshots were inspected during the isolated run (`/tmp/alice-task-calendar-fixed.png`, `/tmp/alice-task-focus-save.png`, `/tmp/alice-task-bulk.png`, `/tmp/alice-task-scroll.png`, `/tmp/alice-task-bottom-menu.png`); they are transient verification artifacts, not required runtime assets. The fixture processes and isolated compositor were shut down after verification.
