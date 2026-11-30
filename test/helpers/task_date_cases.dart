// Expected behavior of the pre-refactor DateTime.tryParse/component policy.
final taskDateCases = <({String? raw, DateTime today, DateTime? day})>[
  for (final raw in <String?>[null, '', 'not-a-date'])
    (raw: raw, today: DateTime(2026, 7, 20), day: null),
  for (final day in [19, 20, 21])
    (
      raw: '2026-07-$day',
      today: DateTime(2026, 7, 20),
      day: DateTime(2026, 7, day),
    ),
  (
    raw: '2026-07-20T12:00:00',
    today: DateTime(2026, 7, 20),
    day: DateTime(2026, 7, 20),
  ),
  (raw: '2026-06-50', today: DateTime(2026, 7, 20), day: DateTime(2026, 7, 20)),
  (
    raw: '2026-07-21T01:00:00+02:00',
    today: DateTime(2026, 7, 20),
    day: DateTime(2026, 7, 20),
  ),
  (
    raw: '2026-07-19T23:00:00-02:00',
    today: DateTime(2026, 7, 20),
    day: DateTime(2026, 7, 20),
  ),
  (raw: '2024-02-29', today: DateTime(2024, 3, 1), day: DateTime(2024, 2, 29)),
  (raw: '2025-02-29', today: DateTime(2025, 3, 1), day: DateTime(2025, 3, 1)),
  (raw: '2025-12-31', today: DateTime(2026, 1, 1), day: DateTime(2025, 12, 31)),
  (raw: '2027-01-01', today: DateTime(2026, 12, 31), day: DateTime(2027, 1, 1)),
];
