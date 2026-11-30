/// Extract components without converting zones, matching task presentation.
DateTime taskLocalDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Deliberately preserves Dart's permissive overflow and offset parsing.
DateTime? parseTaskDueDate(String? value) =>
    value == null ? null : DateTime.tryParse(value);

String formatTaskDateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

enum TaskDueRelation { undated, overdue, today, future }

class TaskDueDate {
  const TaskDueDate({
    required this.day,
    required this.relation,
    required this.matchesCanonicalToday,
  });

  final DateTime? day;
  final TaskDueRelation relation;

  /// Compatibility with the panel summary's raw-string equality. A parseable
  /// timestamp/overflow date can classify as today without matching this flag.
  /// Snapshot counts and sections intentionally use [relation] instead.
  final bool matchesCanonicalToday;
}

TaskDueDate classifyTaskDueDate(String? value, {required DateTime today}) {
  final localToday = taskLocalDay(today);
  final parsed = parseTaskDueDate(value);
  final day = parsed == null ? null : taskLocalDay(parsed);
  return TaskDueDate(
    day: day,
    relation: day == null
        ? TaskDueRelation.undated
        : day.isBefore(localToday)
        ? TaskDueRelation.overdue
        : day == localToday
        ? TaskDueRelation.today
        : TaskDueRelation.future,
    matchesCanonicalToday: value == formatTaskDateKey(localToday),
  );
}
