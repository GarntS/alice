import 'package:alicebar/task_dates.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/task_date_cases.dart';

void main() {
  test('parser and component extraction preserve characterized behavior', () {
    for (final c in taskDateCases) {
      final parsed = parseTaskDueDate(c.raw);
      expect(parsed, c.raw == null ? null : DateTime.tryParse(c.raw!));
      final due = classifyTaskDueDate(
        c.raw,
        today: c.today.add(const Duration(hours: 12)),
      );
      expect(due.day, c.day, reason: '${c.raw}');
      expect(
        due.relation,
        c.day == null
            ? TaskDueRelation.undated
            : c.day!.isBefore(c.today)
            ? TaskDueRelation.overdue
            : c.day == c.today
            ? TaskDueRelation.today
            : TaskDueRelation.future,
      );
      expect(due.matchesCanonicalToday, c.raw == formatTaskDateKey(c.today));
    }
  });

  test('local day takes UTC components without converting to local time', () {
    final value = DateTime.utc(2026, 1, 1, 23, 59);
    final day = taskLocalDay(value);
    expect(day, DateTime(2026, 1, 1));
    expect(day.isUtc, isFalse);
  });

  test('format uses minimum four digit years and two digit month/day', () {
    expect(formatTaskDateKey(DateTime(1, 2, 3)), '0001-02-03');
    expect(formatTaskDateKey(DateTime(9999, 12, 31)), '9999-12-31');
    expect(formatTaskDateKey(DateTime(10000, 1, 1)), '10000-01-01');
    expect(formatTaskDateKey(DateTime(2024, 2, 29, 12)), '2024-02-29');
  });
}
