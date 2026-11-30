import 'dart:async';
import 'package:alicebar/rust_gen/caldav/models.dart';
import 'package:alicebar/snapshot_state.dart';
import 'package:alicebar/widgets/panels/task_panel.dart';
import 'package:alicebar/widgets/panels/task_edit.dart';
import 'package:alicebar/widgets/panels/task_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'helpers/alice_test_helpers.dart';
import 'task_panel_test.dart' show task;

final today = DateTime(2026, 7, 20, 12);
Finder key(String value) => find.byKey(ValueKey(value));

Future<void> pump(
  WidgetTester tester,
  ValueNotifier<List<NormalizedTask>> tasks, {
  TaskEditCallback? onEdit,
  Future<void> Function(TaskResourceIdentity, bool)? onCompletion,
  DateTime Function()? now,
  GlobalKey<TaskPanelState>? panelKey,
  Future<void> Function()? onRefresh,
}) async {
  await pumpAliceWidget(
    tester,
    Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: 348,
        height: 650,
        child: ValueListenableBuilder<List<NormalizedTask>>(
          valueListenable: tasks,
          builder: (_, value, _) => TaskPanel(
            key: panelKey,
            tasks: value,
            syncState: const CalDavSyncState(
              freshness: CalDavFreshness.current,
              hasCachedData: true,
            ),
            now: now ?? () => today,
            scheduleDateRollover: false,
            onRefresh: onRefresh ?? () async {},
            onCompletion: onCompletion ?? (_, _) async {},
            onEdit: onEdit ?? (_, _) async {},
          ),
        ),
      ),
    ),
    size: const Size(420, 780),
  );
}

NormalizedTask edited(NormalizedTask t, TaskEdit e) => NormalizedTask(
  identity: t.identity,
  uid: t.uid,
  title: e.title ?? t.title,
  collectionName: t.collectionName,
  dueDate: e.dueDate ?? t.dueDate,
  completedAtUnixSecs: t.completedAtUnixSecs,
  status: t.status,
  priority: e.priority ?? t.priority,
);

void main() {
  CalDavTaskRow row(WidgetTester tester, String id) =>
      tester.widget<CalDavTaskRow>(key('task-controlled-$id'));

  for (final fail in [false, true]) {
    testWidgets(
      'combined captured bulk, refresh, midnight and counts failure=$fail',
      (tester) async {
        final tasks = ValueNotifier([
          task('a', due: '2026-07-18'),
          task('b', due: '2026-07-19T12:00:00'),
          task('c', due: '2026-07-19'),
          task('d', due: '2026-07-19'),
        ]);
        var now = today;
        final state = AliceSnapshotState(
          config: testConfig(),
          now: () => now,
          scheduleDateRollover: false,
        );
        addTearDown(state.dispose);
        void ingest() => state.ingest(testSnapshot(tasks: tasks.value));
        tasks.addListener(ingest);
        addTearDown(() => tasks.removeListener(ingest));
        ingest();
        final individual = Completer<void>();
        final firstBulk = Completer<void>();
        final completion = Completer<void>();
        final calls = <String>[];
        final panelKey = GlobalKey<TaskPanelState>();
        await pump(
          tester,
          tasks,
          now: () => now,
          panelKey: panelKey,
          onCompletion: (_, _) => completion.future,
          onEdit: (id, edit) async {
            if (edit.title != null) {
              await individual.future;
              return;
            }
            calls.add('${id.resourceHref}:${edit.dueDate}');
            if (id.resourceHref == 'a') await firstBulk.future;
            if (id.resourceHref == 'b' && fail)
              throw StateError('bulk failure');
            tasks.value = [
              for (final t in tasks.value)
                t.identity == id ? edited(t, edit) : t,
            ];
          },
        );
        final pending = row(tester, 'b').onEdit!(
          const TaskEdit(title: 'individual'),
        );
        await tester.pump();
        await tester.tap(key('task-reschedule-overdue'));
        await tester.pump();
        row(tester, 'd').onChanged!(true);
        await tester.pump();
        String summary(String name) => tester
            .widget<Text>(key('task-summary-$name'))
            .textSpan!
            .toPlainText();
        expect(summary('overdue'), '3 Overdue');
        expect(
          state.currentOverdueTaskCount,
          4,
          reason: 'bar projection is authoritative',
        );
        tasks.value = [
          tasks.value[0],
          edited(
            tasks.value[1],
            const TaskEdit(title: 'Server title', priority: TaskPriority.low),
          ),
          edited(tasks.value[2], const TaskEdit(dueDate: '2026-07-22')),
          task('d', due: '2026-07-19', status: TaskStatus.cancelled),
          task('arrival', due: '2026-07-18'),
        ];
        await tester.pump();
        now = DateTime(2026, 7, 21);
        panelKey.currentState!.refreshLocalDate();
        state.refreshTaskDateProjections();
        firstBulk.complete();
        await tester.pump();
        await tester.pump();
        expect(calls, ['a:2026-07-20'], reason: 'b must remain blocked');
        if (fail) {
          individual.completeError(StateError('individual failure'));
        } else {
          individual.complete();
        }
        await tester.pump();
        expect(calls, ['a:2026-07-20', 'b:2026-07-20']);
        completion.complete();
        await tester.pumpAndSettle();
        await pending;
        expect(
          find.text(
            fail
                ? '1 succeeded, 1 failed, 2 skipped'
                : '2 succeeded, 0 failed, 2 skipped',
          ),
          findsOneWidget,
        );
        final b = tasks.value.firstWhere((t) => t.uid == 'b');
        expect(b.title, 'Server title');
        expect(b.priority, TaskPriority.low);
        expect(b.dueDate, fail ? '2026-07-19T12:00:00' : '2026-07-20');
        expect(
          tasks.value.last.dueDate,
          '2026-07-18',
          reason: 'arrival was not captured',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final fail in [false, true]) {
    testWidgets(
      'bulk waits for overlapping edits without a timer, failure=$fail',
      (tester) async {
        final tasks = ValueNotifier([
          task('a', due: '2026-07-18'),
          task('b', due: '2026-07-19'),
        ]);
        final saves = [Completer<void>(), Completer<void>()];
        final calls = <TaskEdit>[];
        await pump(
          tester,
          tasks,
          onEdit: (_, edit) async {
            calls.add(edit);
            if (edit.dueDate == null)
              await saves[edit.title == 'first' ? 0 : 1].future;
          },
        );
        final first = row(tester, 'a').onEdit!(const TaskEdit(title: 'first'));
        final second = row(tester, 'a').onEdit!(
          const TaskEdit(title: 'second'),
        );
        await tester.pump();
        await tester.tap(key('task-reschedule-overdue'));
        await tester.pump();
        expect(calls.length, 2);
        saves[0].complete();
        await tester.pump();
        expect(calls.length, 2);
        expect(row(tester, 'a').pending, isTrue);
        if (fail) {
          saves[1].completeError(StateError('individual failure'));
        } else {
          saves[1].complete();
        }
        // Zero-time pumping must suffice: bulk has no polling interval.
        await tester.pump();
        expect(calls[2].dueDate, '2026-07-20');
        await tester.pump();
        await tester.pump();
        await Future.wait([first, second]);
        expect(calls.where((e) => e.dueDate != null).length, 2);
        expect(find.text('2 succeeded, 0 failed'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final remove in [false, true]) {
    testWidgets(
      'bulk waiting survives ${remove ? 'task removal' : 'panel disposal'}',
      (tester) async {
        final tasks = ValueNotifier([task('a', due: '2026-07-18')]);
        final save = Completer<void>();
        var calls = 0;
        await pump(
          tester,
          tasks,
          onEdit: (_, _) {
            calls++;
            return save.future;
          },
        );
        final pending = row(tester, 'a').onEdit!(const TaskEdit(title: 'held'));
        await tester.pump();
        await tester.tap(key('task-reschedule-overdue'));
        await tester.pump();
        if (remove) {
          tasks.value = [];
          await tester.pump();
          // Edit tickets survive disappearance, unlike completion tickets.
          expect(find.text('0 succeeded, 0 failed, 1 skipped'), findsNothing);
        } else {
          await tester.pumpWidget(const SizedBox());
        }
        save.complete();
        await tester.pump();
        await tester.pump();
        await pending;
        expect(calls, 1);
        if (remove)
          expect(find.text('0 succeeded, 0 failed, 1 skipped'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('detached completion finishing cannot clear a newer completion', (
    tester,
  ) async {
    final tasks = ValueNotifier([task('a')]);
    final saves = [Completer<void>(), Completer<void>()];
    var calls = 0;
    await pump(tester, tasks, onCompletion: (_, _) => saves[calls++].future);
    row(tester, 'a').onChanged!(true);
    await tester.pump();
    tasks.value = [];
    await tester.pump();
    tasks.value = [task('a')];
    await tester.pump();
    row(tester, 'a').onChanged!(false);
    await tester.pump();
    saves[0].complete();
    await tester.pump();
    expect(row(tester, 'a').pending, isTrue);
    row(tester, 'a').onChanged!(true);
    expect(calls, 2, reason: 'completion duplicate guard still holds');
    saves[1].complete();
    await tester.pumpAndSettle();
    expect(row(tester, 'a').pending, isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'title editor matches display typography without underline or layout jump',
    (tester) async {
      final tasks = ValueNotifier([
        edited(task('a'), TaskEdit(title: 'A wrapped title ' * 8)),
      ]);
      final edits = <TaskEdit>[];
      await pump(
        tester,
        tasks,
        onEdit: (_, edit) async {
          edits.add(edit);
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pumpAndSettle();
      final displayed = tester.widget<Text>(key('task-title-a'));
      final height = tester.getSize(key('task-row-a')).height;
      await tester.tap(key('task-expand-a'));
      await tester.pumpAndSettle();
      expect(tester.getSize(key('task-row-a')).height, height);
      await tester.tap(key('task-expand-a'));
      await tester.pumpAndSettle();
      await tester.tap(key('task-title-a'));
      await tester.pumpAndSettle();
      final editor = tester.widget<TextField>(key('task-title-editor-a'));
      expect(editor.style, displayed.style);
      expect(editor.decoration!.isCollapsed, isTrue);
      expect(editor.decoration!.contentPadding, EdgeInsets.zero);
      expect(editor.decoration!.focusedBorder, InputBorder.none);
      expect(editor.decoration!.enabledBorder, InputBorder.none);
      expect(tester.getSize(key('task-row-a')).height, closeTo(height, 1));
      await tester.enterText(key('task-title-editor-a'), 'Updated title');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(edits.single.title, 'Updated title');
      expect(key('task-title-editor-a'), findsNothing);
    },
  );

  testWidgets('inline date preserves row height while pencils fade in', (
    tester,
  ) async {
    final tasks = ValueNotifier([task('a')]);
    await pump(tester, tasks);
    final collapsed = tester.getSize(key('task-row-a')).height;
    await tester.tap(key('task-expand-a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final halfway = tester.getSize(key('task-row-a')).height;
    final opacity = tester
        .widget<Opacity>(
          find
              .ancestor(
                of: key('task-title-pencil-a'),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(opacity, greaterThan(0));
    expect(opacity, lessThan(1));
    await tester.pumpAndSettle();
    final expanded = tester.getSize(key('task-row-a')).height;
    expect(halfway, collapsed);
    expect(expanded, collapsed);
    expect(
      tester.getCenter(key('task-due-editor-a')).dy,
      closeTo(tester.getCenter(key('task-source-a')).dy, 1),
    );
    await tester.tap(key('task-expand-a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(key('task-row-a')).height, collapsed);
    await tester.pumpAndSettle();
    expect(tester.getSize(key('task-row-a')).height, collapsed);
  });

  testWidgets('task transitions respect reduced motion', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, ValueNotifier([task('a')]));
    await tester.tap(key('task-expand-a'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(CalDavTaskRow),
        matching: find.byType(AnimatedSize),
      ),
      findsNothing,
    );
    expect(
      tester
          .widget<AnimatedRotation>(
            find.descendant(
              of: key('task-expand-a'),
              matching: find.byType(AnimatedRotation),
            ),
          )
          .duration,
      Duration.zero,
    );
    expect(key('task-due-calendar-a'), findsOneWidget);
  });

  testWidgets('expanded whitespace collapses without edits or completion', (
    tester,
  ) async {
    final tasks = ValueNotifier([task('a')]);
    final edits = <TaskEdit>[];
    int completions = 0;
    await pump(
      tester,
      tasks,
      onEdit: (_, edit) async {
        edits.add(edit);
      },
      onCompletion: (_, _) async {
        completions++;
      },
    );
    await tester.tap(key('task-expand-a'));
    await tester.pumpAndSettle();
    final row = tester.getRect(key('task-row-a'));
    await tester.tapAt(row.bottomRight - const Offset(60, 2));
    await tester.pump();
    expect(key('task-due-editor-a'), findsNothing);
    await tester.tap(key('task-expand-a'));
    await tester.pumpAndSettle();
    final expanded = tester.getRect(key('task-row-a'));
    await tester.tapAt(expanded.topLeft + const Offset(50, 2));
    await tester.pump();
    expect(key('task-due-editor-a'), findsNothing);
    expect(edits, isEmpty);
    expect(completions, 0);
  });

  testWidgets(
    'expanded pencil affordances activate each editor without collapsing',
    (tester) async {
      final tasks = ValueNotifier([task('a')]);
      final edits = <TaskEdit>[];
      await pump(
        tester,
        tasks,
        onEdit: (_, edit) async {
          edits.add(edit);
        },
      );
      for (final field in ['title', 'priority', 'due']) {
        expect(key('task-$field-pencil-a'), findsNothing);
      }
      await tester.tap(key('task-expand-a'));
      await tester.pumpAndSettle();
      for (final field in ['title', 'priority', 'due']) {
        expect(key('task-$field-pencil-a'), findsOneWidget);
      }
      await tester.tap(key('task-title-pencil-a'));
      await tester.pump();
      expect(key('task-title-editor-a'), findsOneWidget);
      expect(key('task-due-editor-a'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(key('task-priority-pencil-a'));
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<TaskPriority>), findsNWidgets(5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(key('task-due-pencil-a'));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarDatePicker), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(key('task-due-editor-a'), findsOneWidget);
      expect(edits, isEmpty);
    },
  );

  testWidgets('priority outlines cover every level and completed muting', (
    tester,
  ) async {
    final tasks = ValueNotifier([
      for (final p in TaskPriority.values) task(p.name, priority: p),
      task(
        'done',
        priority: TaskPriority.urgent,
        status: TaskStatus.completed,
        completed: today.millisecondsSinceEpoch ~/ 1000,
      ),
    ]);
    await pump(tester, tasks);
    final context = tester.element(find.byType(TaskPanel));
    for (final p in TaskPriority.values) {
      expect(
        tester.widget<Checkbox>(key('task-checkbox-${p.name}')).side!.color,
        taskPriorityColor(context, p).withValues(alpha: 1),
      );
    }
    expect(
      tester.widget<Checkbox>(key('task-checkbox-done')).side!.color,
      taskPriorityColor(context, TaskPriority.urgent).withValues(alpha: .55),
    );
  });

  testWidgets(
    'single expansion switches, survives regrouping and clears on removal',
    (tester) async {
      final tasks = ValueNotifier([
        task('a', due: '2026-07-19'),
        task(
          'b',
          status: TaskStatus.completed,
          completed: today.millisecondsSinceEpoch ~/ 1000,
        ),
      ]);
      int completions = 0;
      await pump(
        tester,
        tasks,
        onCompletion: (_, _) async {
          completions++;
        },
      );
      await tester.tap(key('task-title-a'));
      await tester.pump();
      expect(key('task-due-editor-a'), findsOneWidget);
      await tester.tap(key('task-expand-b'));
      await tester.pump();
      expect(key('task-due-editor-a'), findsNothing);
      expect(key('task-due-editor-b'), findsOneWidget);
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      tasks.value = [
        edited(tasks.value.first, const TaskEdit(dueDate: '2026-07-20')),
        tasks.value.last,
      ];
      await tester.pump();
      expect(key('task-due-editor-a'), findsOneWidget);
      tasks.value = [tasks.value.last];
      await tester.pump();
      expect(key('task-due-editor-a'), findsNothing);
      expect(completions, 0);
      expect(find.byTooltip('Expand task'), findsOneWidget);
    },
  );

  testWidgets(
    'title Enter deduplicates focus loss, delayed snapshots retain active drafts',
    (tester) async {
      final tasks = ValueNotifier([task('a'), task('b')]);
      final calls = <TaskEdit>[];
      final save = Completer<void>();
      await pump(
        tester,
        tasks,
        onEdit: (_, e) {
          calls.add(e);
          return save.future;
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      await tester.tap(key('task-title-a'));
      await tester.pump();
      await tester.enterText(key('task-title-editor-a'), 'New title');
      tasks.value = [...tasks.value];
      await tester.pump();
      expect(
        tester.widget<TextField>(key('task-title-editor-a')).controller!.text,
        'New title',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.single.title, 'New title');
      save.complete();
      await tester.pumpAndSettle();
      expect(key('task-title-editor-a'), findsNothing);
      expect(calls.length, 1);
    },
  );

  testWidgets(
    'title blank validation Escape unchanged and failed draft retry',
    (tester) async {
      final tasks = ValueNotifier([task('a'), task('b')]);
      final calls = <TaskEdit>[];
      bool fail = true;
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          calls.add(e);
          if (fail) throw StateError('save failed');
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      await tester.tap(key('task-title-a'));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls, isEmpty);
      await tester.tap(key('task-title-a'));
      await tester.pump();
      await tester.enterText(key('task-title-editor-a'), '  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Title must not be blank'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(key('task-title-editor-a'), findsNothing);
      await tester.tap(key('task-title-a'));
      await tester.pump();
      await tester.enterText(key('task-title-editor-a'), 'Retry me');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('task-title-editor-a')).controller!.text,
        'Retry me',
      );
      expect(find.textContaining('Save failed;'), findsOneWidget);
      fail = false;
      await tester.tap(key('task-title-editor-a'));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(calls.length, 2);
      expect(key('task-title-editor-a'), findsNothing);
    },
  );

  testWidgets('switching expansion commits changed title on focus loss', (
    tester,
  ) async {
    final tasks = ValueNotifier([task('a'), task('b')]);
    final calls = <TaskEdit>[];
    await pump(
      tester,
      tasks,
      onEdit: (_, e) async {
        calls.add(e);
      },
    );
    await tester.tap(key('task-expand-a'));
    await tester.pump();
    await tester.tap(key('task-title-a'));
    await tester.pump();
    await tester.enterText(key('task-title-editor-a'), 'Changed');
    await tester.tap(key('task-expand-b'));
    await tester.pumpAndSettle();
    expect(calls.single.title, 'Changed');
    expect(key('task-due-editor-b'), findsOneWidget);
  });

  testWidgets(
    'priority menu ordered cancellation unchanged selection and authoritative update',
    (tester) async {
      final tasks = ValueNotifier([task('a', priority: TaskPriority.low)]);
      final calls = <TaskEdit>[];
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          calls.add(e);
          tasks.value = [edited(tasks.value.single, e)];
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<PopupMenuItem<TaskPriority>>(
              find.byType(PopupMenuItem<TaskPriority>),
            )
            .map((item) => item.value),
        TaskPriority.values,
      );
      for (final item in find.byType(PopupMenuItem<TaskPriority>).evaluate()) {
        expect(tester.getSize(find.byWidget(item.widget)).height, 30);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Low').last);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Urgent').last);
      await tester.pumpAndSettle();
      expect(calls.single.priority, TaskPriority.urgent);
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<TaskPriority>), findsNothing);
      expect(
        tester.widget<Checkbox>(key('task-checkbox-a')).side!.color,
        Theme.of(tester.element(find.byType(TaskPanel))).colorScheme.error,
      );
    },
  );

  testWidgets(
    'calendar initializes undated today cancels and assigns date without time or clearing',
    (tester) async {
      final tasks = ValueNotifier([task('a', due: null)]);
      final calls = <TaskEdit>[];
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          calls.add(e);
          tasks.value = [edited(tasks.value.single, e)];
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pumpAndSettle();
      expect(find.text('No due date'), findsWidgets);
      await tester.tap(key('task-due-editor-a'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
            .initialDate,
        DateTime(2026, 7, 20),
      );
      expect(find.text('Clear'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(key('task-due-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('21').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(calls.single.dueDate, '2026-07-21');
      expect(find.text('21 July'), findsWidgets);
      expect(key('task-due-calendar-a'), findsOneWidget);
      final dateLabel = tester.widget<Text>(
        find.descendant(
          of: key('task-due-editor-a'),
          matching: find.byType(Text),
        ),
      );
      final folderLabel = tester.widget<Text>(key('task-source-a'));
      expect(dateLabel.style?.fontSize, folderLabel.style?.fontSize);
      expect(dateLabel.style?.color, folderLabel.style?.color);
      expect(dateLabel.style?.fontWeight, folderLabel.style?.fontWeight);
      expect(find.text('Due 21 July'), findsNothing);
      expect(find.textContaining('12:00'), findsNothing);
      expect(key('task-due-editor-a'), findsOneWidget);
    },
  );

  testWidgets(
    'bulk captures eligible tasks blocks duplicates and reports mixed results',
    (tester) async {
      final tasks = ValueNotifier([
        task('a', due: '2026-07-18'),
        task('b', due: '2026-07-19'),
        task('today'),
        task('future', due: '2026-07-21'),
        task('undated', due: null),
        task('cancelled', status: TaskStatus.cancelled),
      ]);
      final first = Completer<void>();
      final calls = <String>[];
      await pump(
        tester,
        tasks,
        onEdit: (id, e) async {
          calls.add(id.resourceHref);
          if (id.resourceHref == 'a') {
            await first.future;
            tasks.value = [
              for (final t in tasks.value) t.identity == id ? edited(t, e) : t,
            ];
          } else {
            throw StateError('failed');
          }
        },
      );
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pump();
      expect(find.text('Rescheduling 0/2…'), findsOneWidget);
      expect(
        tester.widget<TextButton>(key('task-reschedule-overdue')).onPressed,
        isNull,
      );
      first.complete();
      await tester.pumpAndSettle();
      expect(calls, ['a', 'b']);
      expect(find.text('1 succeeded, 1 failed'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pumpAndSettle();
      expect(calls, ['a', 'b', 'b']);
    },
  );

  testWidgets(
    'bulk skips changed captured tasks excludes arrivals and captures day across midnight',
    (tester) async {
      final tasks = ValueNotifier([
        task('a', due: '2026-07-18'),
        task('b', due: '2026-07-19'),
      ]);
      final first = Completer<void>();
      final dates = <String>[];
      var now = today;
      final panelKey = GlobalKey<TaskPanelState>();
      await pump(
        tester,
        tasks,
        panelKey: panelKey,
        now: () => now,
        onEdit: (id, e) async {
          dates.add(e.dueDate!);
          await first.future;
          tasks.value = [
            edited(tasks.value.first, e),
            edited(tasks.value.last, const TaskEdit(dueDate: '2026-07-22')),
            task('arrival', due: '2026-07-19'),
          ];
        },
      );
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pump();
      now = DateTime(2026, 7, 21);
      panelKey.currentState!.refreshLocalDate();
      first.complete();
      await tester.pumpAndSettle();
      expect(dates, ['2026-07-20']);
      expect(find.text('1 succeeded, 0 failed, 1 skipped'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
    },
  );

  testWidgets(
    'failed priority and existing-date edits retain authoritative values',
    (tester) async {
      final tasks = ValueNotifier([task('a', priority: TaskPriority.low)]);
      final calls = <TaskEdit>[];
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          calls.add(e);
          throw StateError('Save rejected');
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Do Now').last);
      await tester.pumpAndSettle();
      expect(find.text('Low'), findsOneWidget);
      expect(find.textContaining('Save rejected'), findsOneWidget);
      await tester.tap(key('task-due-editor-a'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
            .initialDate,
        DateTime(2026, 7, 20),
      );
      await tester.tap(find.text('20').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(calls.length, 1); // unchanged date is not submitted
      await tester.tap(key('task-due-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('22').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(calls.last.dueDate, '2026-07-22');
      expect(tasks.value.single.dueDate, '2026-07-20');
      expect(key('task-due-editor-a'), findsOneWidget);
    },
  );

  testWidgets(
    'title focus moves to priority without losing either field and completion stays checkbox-only',
    (tester) async {
      final tasks = ValueNotifier([task('a', priority: TaskPriority.low)]);
      final calls = <TaskEdit>[];
      int completions = 0;
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          calls.add(e);
          tasks.value = [edited(tasks.value.single, e)];
        },
        onCompletion: (_, _) async {
          completions++;
        },
      );
      await tester.tap(key('task-expand-a'));
      await tester.pump();
      await tester.tap(key('task-title-a'));
      await tester.pump();
      await tester.enterText(key('task-title-editor-a'), 'Changed');
      tester.state<EditableTextState>(find.byType(EditableText)).hideToolbar();
      await tester.pumpAndSettle();
      await tester.tap(key('task-priority-editor-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Do Now').last);
      await tester.pumpAndSettle();
      expect(calls.where((e) => e.title != null).length, 1);
      expect(tasks.value.single.title, 'Changed');
      expect(tasks.value.single.priority, TaskPriority.doNow);
      expect(completions, 0);
      await tester.tap(key('task-checkbox-a'));
      await tester.pumpAndSettle();
      expect(completions, 1);
      expect(key('task-due-editor-a'), findsOneWidget);
    },
  );

  testWidgets(
    'expansion keyboard semantics and long titles remain compact and scrollable',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final tasks = ValueNotifier([task('a'), task('b')]);
      await pump(tester, tasks);
      final button = tester.widget<IconButton>(key('task-expand-a'));
      expect(button.tooltip, 'Expand task');
      button.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(key('task-due-editor-a'), findsOneWidget);
      expect(
        tester.widget<IconButton>(key('task-expand-a')).tooltip,
        'Collapse task',
      );
      tasks.value = [
        edited(tasks.value.first, TaskEdit(title: 'A long title ' * 40)),
        tasks.value.last,
      ];
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump();
      semantics.dispose();
    },
  );

  testWidgets(
    'bulk overlaps individual edits completion refresh and midnight without stale replacements',
    (tester) async {
      final tasks = ValueNotifier([
        task('a', due: '2026-07-18'),
        task('b', due: '2026-07-19'),
        task('c'),
      ]);
      final bulkSave = Completer<void>();
      final completion = Completer<void>();
      final edits = <String>[];
      var now = today;
      final panelKey = GlobalKey<TaskPanelState>();
      await pump(
        tester,
        tasks,
        panelKey: panelKey,
        now: () => now,
        onEdit: (id, e) async {
          edits.add('${id.resourceHref}:${e.dueDate ?? e.priority?.name}');
          if (id.resourceHref == 'a') await bulkSave.future;
          tasks.value = [
            for (final t in tasks.value) t.identity == id ? edited(t, e) : t,
          ];
        },
        onCompletion: (_, _) => completion.future,
        onRefresh: () async {
          tasks.value = [
            for (final t in tasks.value)
              t.uid == 'a'
                  ? edited(t, const TaskEdit(title: 'Server title'))
                  : t,
          ];
        },
      );
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pump();
      await tester.tap(key('task-expand-c'));
      await tester.pump();
      await tester.tap(key('task-priority-editor-c'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Do Now').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(key('task-checkbox-b'));
      await tester.pump();
      await tester.tap(key('task-panel-refresh'));
      await tester.pump();
      now = DateTime(2026, 7, 21);
      panelKey.currentState!.refreshLocalDate();
      bulkSave.complete();
      await tester.pump();
      await tester.pump();
      completion.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(edits, ['a:2026-07-20', 'c:doNow']);
      expect(tasks.value.first.title, 'Server title');
      expect(tasks.value.first.dueDate, '2026-07-20');
      expect(tasks.value.last.priority, TaskPriority.doNow);
      expect(find.text('1 succeeded, 0 failed, 1 skipped'), findsOneWidget);
    },
  );

  testWidgets(
    'bulk success removes section and total failure preserves dates',
    (tester) async {
      final tasks = ValueNotifier([task('a', due: '2026-07-18')]);
      bool fail = true;
      await pump(
        tester,
        tasks,
        onEdit: (_, e) async {
          if (fail) throw StateError('failed');
          tasks.value = [edited(tasks.value.single, e)];
        },
      );
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pumpAndSettle();
      expect(find.text('0 succeeded, 1 failed'), findsOneWidget);
      expect(tasks.value.single.dueDate, '2026-07-18');
      fail = false;
      await tester.tap(key('task-reschedule-overdue'));
      await tester.pumpAndSettle();
      expect(find.text('1 succeeded, 0 failed'), findsOneWidget);
      expect(key('task-reschedule-overdue'), findsNothing);
      expect(find.text('Overdue'), findsNothing);
      expect(tasks.value.single.dueDate, '2026-07-20');
    },
  );
}
