import 'dart:io';

import 'package:alicebar/widgets/panels/clock_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/alice_test_helpers.dart';

void main() {
  test('process timezone has the requested offsets', () {
    final january = DateTime(2026, 1).timeZoneOffset;
    final july = DateTime(2026, 7).timeZoneOffset;
    if (Platform.environment['TZ'] == 'America/New_York') {
      expect(january, const Duration(hours: -5));
      expect(july, const Duration(hours: -4));
      expect(january, isNot(july));
    } else if (Platform.environment['TZ'] == 'UTC') {
      expect(january, Duration.zero);
      expect(july, Duration.zero);
    }
  });

  for (final fixture in [
    (2026, 3, '2026-03-01', '2026-04-11'),
    (2026, 1, '2025-12-28', '2026-02-07'),
    (2028, 2, '2028-01-30', '2028-03-11'),
  ]) {
    testWidgets('${fixture.$1}-${fixture.$2} has consecutive aligned dates', (
      tester,
    ) async {
      await pumpAliceWidget(
        tester,
        SizedBox(
          width: 320,
          height: 360,
          child: AliceCalendar(
            selectedDate: DateTime(fixture.$1, fixture.$2, 15),
            onDateSelected: (_) {},
          ),
        ),
      );
      expectNoFlutterErrors();
      final keys = tester
          .widgetList<InkWell>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is InkWell &&
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith(
                    'calendar-day-',
                  ),
            ),
          )
          .map((cell) => (cell.key! as ValueKey<String>).value.substring(13))
          .toList();
      expect(keys, hasLength(42));
      expect(keys.toSet(), hasLength(42));
      expect(keys.first, fixture.$3);
      expect(keys.last, fixture.$4);
      final start = DateTime.parse(fixture.$3);
      for (var i = 0; i < keys.length; i++) {
        final date = DateTime.parse(keys[i]);
        expect(date, DateTime(start.year, start.month, start.day + i));
        expect(date.weekday % 7, i % 7);
      }
      if (fixture.$1 == 2028) {
        expect(keys.where((key) => key == '2028-02-29'), hasLength(1));
        expect(keys.indexOf('2028-02-29') % 7, 2);
      }
    });
  }

  testWidgets('November 2026 has distinct aligned local dates', (tester) async {
    final selected = <DateTime>[];
    await pumpAliceWidget(
      tester,
      SizedBox(
        width: 320,
        height: 360,
        child: AliceCalendar(
          selectedDate: DateTime(2026, 11, 15),
          onDateSelected: selected.add,
        ),
      ),
    );
    expectNoFlutterErrors();
    final keys = tester
        .widgetList<InkWell>(
          find.byWidgetPredicate(
            (widget) =>
                widget is InkWell &&
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'calendar-day-',
                ),
          ),
        )
        .map((cell) => (cell.key! as ValueKey<String>).value.substring(13))
        .toList();
    expect(keys, hasLength(42));
    expect(keys.toSet(), hasLength(42));
    expect(keys.first, '2026-11-01');
    expect(keys.last, '2026-12-12');
    for (var i = 0; i < keys.length; i++) {
      expect(DateTime.parse(keys[i]), DateTime(2026, 11, 1 + i));
      expect(DateTime.parse(keys[i]).weekday % 7, i % 7);
    }
    expect(keys.indexOf('2026-11-01'), 0);
    expect(keys.indexOf('2026-11-02'), 1);
    expect(keys.indexOf('2026-11-29'), 28);
    await tester.tap(find.byKey(const ValueKey('calendar-day-2026-11-29')));
    await tester.pump();
    expect(selected, [DateTime(2026, 11, 29)]);
    expect(selected.single.isUtc, isFalse);
  });
}
