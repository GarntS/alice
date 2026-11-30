import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../rust_gen/caldav/models.dart';
import '../../task_operations.dart';
import '../../task_dates.dart';
import '../alice_icon.dart';
import 'task_panel_model.dart';
import 'task_row.dart';
import 'task_edit.dart';

class TaskPanel extends StatefulWidget {
  const TaskPanel({
    super.key,
    required this.tasks,
    required this.syncState,
    required this.onRefresh,
    required this.onCompletion,
    this.onEdit,
    this.now,
    this.scheduleDateRollover = true,
  });

  final List<NormalizedTask> tasks;
  final CalDavSyncState syncState;
  final Future<void> Function() onRefresh;
  final Future<void> Function(TaskResourceIdentity identity, bool completed)
  onCompletion;
  final TaskEditCallback? onEdit;
  final DateTime Function()? now;
  final bool scheduleDateRollover;

  @override
  State<TaskPanel> createState() => TaskPanelState();
}

class TaskPanelState extends State<TaskPanel> {
  final Map<String, bool> _optimisticCompletion = {};
  final TaskOperations _operations = TaskOperations();
  bool _refreshPending = false;
  final Map<String, TaskTitleDraft> _drafts = {};
  String? _expanded;
  bool _bulkPending = false;
  int _bulkDone = 0;
  int _bulkTotal = 0;
  String? _bulkResult;
  String? _actionError;
  Timer? _dateTimer;
  final ScrollController _taskScrollController = ScrollController();
  late DateTime _today;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _today = taskLocalDay(_now);
    if (widget.scheduleDateRollover) _scheduleRollover();
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestRefresh());
  }

  @override
  void didUpdateWidget(TaskPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final authoritative = {
      for (final task in widget.tasks)
        task.identity.resourceHref: task.status == TaskStatus.completed,
    };
    _optimisticCompletion.removeWhere(
      (href, completed) => authoritative[href] == completed,
    );
    _operations.detachCompletionForMissingTasks(authoritative.keys.toSet());
    final visible = buildTaskSections(_effectiveTasks, today: _today)
        .expand((section) => section.tasks)
        .map((task) => task.identity.resourceHref)
        .toSet();
    if (!visible.contains(_expanded)) _expanded = null;
    for (final task in widget.tasks) {
      final draft = _drafts[task.identity.resourceHref];
      if (draft != null && !draft.editing && draft.submitting == null) {
        draft.baseline = task.title;
        draft.controller.text = task.title;
      }
    }
  }

  @override
  void dispose() {
    _dateTimer?.cancel();
    _operations.dispose();
    _taskScrollController.dispose();
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  @visibleForTesting
  void refreshLocalDate() {
    setState(() {
      _today = taskLocalDay(_now);
      final visible = buildTaskSections(_effectiveTasks, today: _today)
          .expand((section) => section.tasks)
          .any((task) => task.identity.resourceHref == _expanded);
      if (!visible) _expanded = null;
    });
  }

  void _scheduleRollover() {
    _dateTimer?.cancel();
    final now = _now;
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _dateTimer = Timer(tomorrow.difference(now), () {
      if (!mounted) return;
      refreshLocalDate();
      _scheduleRollover();
    });
  }

  Future<void> _requestRefresh() async {
    if (_refreshPending ||
        widget.syncState.freshness == CalDavFreshness.loading) {
      return;
    }
    setState(() => _refreshPending = true);
    try {
      await widget.onRefresh();
    } catch (error) {
      if (mounted) setState(() => _actionError = _safeActionError(error));
    } finally {
      if (mounted) setState(() => _refreshPending = false);
    }
  }

  Future<void> _toggle(NormalizedTask task, bool completed) async {
    final href = task.identity.resourceHref;
    if (_operations.isCompletionPending(href)) return;
    final ticket = _operations.begin(href, TaskOperationKind.completion);
    setState(() {
      _optimisticCompletion[href] = completed;
      _actionError = null;
    });
    try {
      await widget.onCompletion(task.identity, completed);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _optimisticCompletion.remove(href);
        _actionError = _safeActionError(error);
      });
    } finally {
      _operations.finish(ticket);
      if (mounted) setState(() {});
    }
  }

  NormalizedTask? _latest(String href) {
    for (final task in _effectiveTasks) {
      if (task.identity.resourceHref == href) return task;
    }
    return null;
  }

  void _expand(NormalizedTask task) {
    final old = _expanded == null ? null : _latest(_expanded!);
    if (old != null && _drafts[_expanded]?.editing == true) _commitTitle(old);
    setState(
      () => _expanded = _expanded == task.identity.resourceHref
          ? null
          : task.identity.resourceHref,
    );
  }

  void _startTitle(NormalizedTask task) {
    final draft = _drafts.putIfAbsent(
      task.identity.resourceHref,
      () => TaskTitleDraft(task.title),
    );
    setState(() {
      draft.editing = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && draft.editing) draft.focus.requestFocus();
    });
  }

  void _cancelTitle(NormalizedTask task) {
    final draft = _drafts[task.identity.resourceHref]!;
    setState(() {
      draft.editing = false;
      draft.controller.text = draft.baseline;
      draft.error = null;
    });
    draft.focus.unfocus();
  }

  Future<void> _commitTitle(NormalizedTask task) async {
    final draft = _drafts[task.identity.resourceHref]!;
    final title = draft.controller.text;
    if (draft.submitting != null || !draft.editing) return;
    if (title.trim().isEmpty) {
      setState(() => draft.error = 'Title must not be blank');
      draft.focus.requestFocus();
      return;
    }
    if (title == draft.baseline) {
      setState(() => draft.editing = false);
      return;
    }
    draft.submitting = title;
    draft.error = null;
    try {
      await _edit(task, TaskEdit(title: title));
      if (!mounted) return;
      setState(() {
        draft.baseline = title;
        if (draft.controller.text == title) draft.editing = false;
      });
    } catch (_) {
      if (mounted)
        setState(
          () => draft.error = 'Save failed; edit or press Enter to retry',
        );
    } finally {
      draft.submitting = null;
    }
  }

  Future<void> _edit(NormalizedTask task, TaskEdit edit) async {
    final callback = widget.onEdit;
    if (callback == null) throw StateError('Task editing is unavailable');
    final href = task.identity.resourceHref;
    final ticket = _operations.begin(href, TaskOperationKind.edit);
    setState(() {
      _actionError = null;
    });
    try {
      await callback(task.identity, edit);
    } catch (error) {
      if (mounted) setState(() => _actionError = _safeActionError(error));
      rethrow;
    } finally {
      _operations.finish(ticket);
      if (mounted) setState(() {});
    }
  }

  Future<void> _editFromRow(NormalizedTask task, TaskEdit edit) async {
    try {
      await _edit(task, edit);
    } catch (_) {
      /* Visible panel error. */
    }
  }

  Future<void> _rescheduleOverdue() async {
    if (_bulkPending || widget.onEdit == null) return;
    final date = taskLocalDay(_now);
    bool eligible(NormalizedTask task) =>
        task.status == TaskStatus.active &&
        classifyTaskDueDate(task.dueDate, today: date).relation ==
            TaskDueRelation.overdue;

    final captured = _effectiveTasks
        .where(eligible)
        .map((task) => task.identity.resourceHref)
        .toList();
    setState(() {
      _bulkPending = true;
      _bulkDone = 0;
      _bulkTotal = captured.length;
      _bulkResult = null;
    });
    int succeeded = 0, failed = 0, skipped = 0;
    for (final href in captured) {
      if (!mounted) return;
      // Wait for already-submitted individual changes before rechecking state.
      await _operations.waitUntilIdle(href);
      if (!mounted) return;
      final task = _latest(href);
      if (task == null || !eligible(task)) {
        skipped++;
      } else {
        try {
          await _edit(task, TaskEdit(dueDate: formatTaskDateKey(date)));
          succeeded++;
        } catch (_) {
          failed++;
        }
      }
      if (mounted) {
        setState(() => _bulkDone++);
        await WidgetsBinding.instance.endOfFrame;
      }
    }
    if (mounted)
      setState(() {
        _bulkPending = false;
        _bulkResult =
            '$succeeded succeeded, $failed failed${skipped == 0 ? '' : ', $skipped skipped'}';
      });
  }

  Widget _row(NormalizedTask task) {
    final href = task.identity.resourceHref;
    final draft = _drafts.putIfAbsent(href, () => TaskTitleDraft(task.title));
    return CalDavTaskRow(
      key: ValueKey('task-controlled-$href'),
      task: task,
      completed: task.status == TaskStatus.completed,
      pending: _operations.isPending(href),
      onChanged: (completed) => _toggle(task, completed),
      expanded: _expanded == href,
      onExpand: () => _expand(task),
      draft: draft,
      onTitleStart: () => _startTitle(task),
      onTitleCommit: () => _commitTitle(task),
      onTitleCancel: () => _cancelTitle(task),
      onEdit: widget.onEdit == null ? null : (edit) => _editFromRow(task, edit),
      now: _now,
    );
  }

  List<NormalizedTask> get _effectiveTasks => widget.tasks
      .map((task) {
        final override = _optimisticCompletion[task.identity.resourceHref];
        if (override == null) return task;
        return NormalizedTask(
          identity: task.identity,
          uid: task.uid,
          title: task.title,
          collectionName: task.collectionName,
          dueDate: task.dueDate,
          completedAtUnixSecs: override
              ? _now.millisecondsSinceEpoch ~/ 1000
              : null,
          status: override ? TaskStatus.completed : TaskStatus.active,
          priority: task.priority,
        );
      })
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final effective = _effectiveTasks;
    final sections = buildTaskSections(effective, today: _today);
    final activeCount = effective
        .where((task) => task.status == TaskStatus.active)
        .length;
    final dueToday = effective.where((task) {
      return task.status == TaskStatus.active &&
          classifyTaskDueDate(
            task.dueDate,
            today: _today,
          ).matchesCanonicalToday;
    }).length;
    final overdue = effective.where((task) {
      return task.status == TaskStatus.active &&
          classifyTaskDueDate(task.dueDate, today: _today).relation ==
              TaskDueRelation.overdue;
    }).length;
    final noCacheLoading =
        widget.syncState.freshness == CalDavFreshness.loading &&
        !widget.syncState.hasCachedData &&
        effective.isEmpty;
    final currentEmpty =
        widget.syncState.freshness == CalDavFreshness.current &&
        sections.isEmpty;

    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('task-panel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Tasks',
                  key: const ValueKey('task-panel-title'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary,
                    fontSize: 20,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('task-panel-refresh'),
                tooltip: 'Refresh tasks',
                color: theme.colorScheme.primary,
                onPressed:
                    _refreshPending ||
                        widget.syncState.freshness == CalDavFreshness.loading
                    ? null
                    : _requestRefresh,
                icon: _refreshPending
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const AliceIcon(AliceIcons.refresh),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _TaskSummary(
          activeCount: activeCount,
          dueToday: dueToday,
          overdue: overdue,
        ),
        const SizedBox(height: 10),
        if (widget.syncState.freshness == CalDavFreshness.stale)
          const _StateBanner(
            key: ValueKey('task-panel-stale'),
            icon: AliceIcons.cloudSlash,
            message: 'Showing stale cached tasks',
          ),
        if (widget.syncState.freshness == CalDavFreshness.error)
          _StateBanner(
            key: const ValueKey('task-panel-sync-error'),
            icon: AliceIcons.warningCircle,
            message: widget.syncState.error ?? 'Task synchronization failed',
            error: true,
          ),
        if (_actionError != null)
          _StateBanner(
            key: const ValueKey('task-panel-action-error'),
            icon: AliceIcons.warningCircle,
            message: _actionError!,
            error: true,
          ),
        if (_bulkPending || _bulkResult != null)
          Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              _bulkPending
                  ? 'Rescheduling $_bulkDone/$_bulkTotal…'
                  : _bulkResult!,
              key: const ValueKey('task-bulk-feedback'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (noCacheLoading)
          const _PanelPlaceholder(
            key: ValueKey('task-panel-loading'),
            icon: AliceIcons.sync,
            message: 'Loading tasks…',
            loading: true,
          )
        else if (currentEmpty)
          const _PanelPlaceholder(
            key: ValueKey('task-panel-empty'),
            icon: AliceIcons.checkCircle,
            message: 'No tasks to show',
          )
        else
          Flexible(
            child: Scrollbar(
              controller: _taskScrollController,
              child: ListView.builder(
                controller: _taskScrollController,
                key: const ValueKey('task-panel-list'),
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: sections.length,
                itemBuilder: (context, index) => _TaskSectionView(
                  section: sections[index],
                  today: _today,
                  rowBuilder: _row,
                  onReschedule: widget.onEdit == null || _bulkPending
                      ? null
                      : _rescheduleOverdue,
                  showReschedule: widget.onEdit != null,
                ),
              ),
            ),
          ),
        if (widget.syncState.lastSuccessUnixSecs != null)
          _LastSyncFooter(timestamp: widget.syncState.lastSuccessUnixSecs!),
      ],
    );
  }
}

class _TaskSectionView extends StatelessWidget {
  const _TaskSectionView({
    required this.section,
    required this.today,
    required this.rowBuilder,
    required this.onReschedule,
    required this.showReschedule,
  });

  final TaskSection section;
  final DateTime today;
  final Widget Function(NormalizedTask task) rowBuilder;
  final VoidCallback? onReschedule;
  final bool showReschedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: ValueKey('task-section-${section.kind.name}-${section.date}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: ValueKey(
            'task-section-label-${section.kind.name}-${section.date}',
          ),
          padding: const EdgeInsets.fromLTRB(2, 9, 2, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _TaskSectionTitle(section: section, today: today),
              ),
              if (section.kind == TaskSectionKind.overdue && showReschedule)
                Flexible(
                  child: TextButton(
                    key: const ValueKey('task-reschedule-overdue'),
                    onPressed: onReschedule,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text(
                      'Reschedule Overdue Tasks',
                      style: TextStyle(fontSize: 10),
                    ),
                  ),
                ),
              Text(
                '${section.tasks.length} ${section.tasks.length == 1 ? 'task' : 'tasks'}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
        for (final task in section.tasks) rowBuilder(task),
      ],
    );
  }
}

class _TaskSectionTitle extends StatelessWidget {
  const _TaskSectionTitle({required this.section, required this.today});

  final TaskSection section;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.titleSmall?.copyWith(
      color: theme.colorScheme.onSurface,
      fontSize: 15,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    final date = section.date;
    if (date == null ||
        section.kind == TaskSectionKind.undated ||
        section.kind == TaskSectionKind.completedToday) {
      return Text(taskSectionHeader(section, today), style: baseStyle);
    }

    final prefix = section.kind == TaskSectionKind.today
        ? 'Today - ${date.day} '
        : '${date.day} ';
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: prefix),
          TextSpan(
            text: taskMonthName(date.month),
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (date.year != today.year) TextSpan(text: ' ${date.year}'),
        ],
      ),
      style: baseStyle?.copyWith(color: theme.colorScheme.onSurface),
    );
  }
}

class _TaskSummary extends StatelessWidget {
  const _TaskSummary({
    required this.activeCount,
    required this.dueToday,
    required this.overdue,
  });

  final int activeCount;
  final int dueToday;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('task-panel-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _TaskMetric(
                icon: AliceIcons.listChecks,
                value: activeCount,
                label: 'Active',
                color: colors.primary,
              ),
            ),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _TaskMetric(
                icon: AliceIcons.calendar,
                value: dueToday,
                label: 'Today',
                color: colors.onSurface,
              ),
            ),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _TaskMetric(
                icon: AliceIcons.warningCircle,
                value: overdue,
                label: 'Overdue',
                color: colors.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskMetric extends StatelessWidget {
  const _TaskMetric({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  final AliceIconDescriptor icon;
  final int value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AliceIcon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$value',
                style: TextStyle(color: color, fontWeight: FontWeight.w800),
              ),
              TextSpan(
                text: ' $label',
                style: TextStyle(color: color, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          key: ValueKey('task-summary-${label.toLowerCase()}'),
          style: theme.textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _PanelPlaceholder extends StatelessWidget {
  const _PanelPlaceholder({
    super.key,
    required this.icon,
    required this.message,
    this.loading = false,
  });

  final AliceIconDescriptor icon;
  final String message;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            AliceIcon(icon, color: theme.colorScheme.primary),
          const SizedBox(height: 8),
          Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _LastSyncFooter extends StatelessWidget {
  const _LastSyncFooter({required this.timestamp});

  final int timestamp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('task-panel-last-success'),
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AliceIcon(
            AliceIcons.cloudCheck,
            size: 13,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              'Last successful sync: ${_formatLastSuccess(timestamp)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StateBanner extends StatelessWidget {
  const _StateBanner({
    super.key,
    required this.icon,
    required this.message,
    this.error = false,
  });

  final AliceIconDescriptor icon;
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final color = error
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.tertiary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 3, 4, 9),
      child: Row(
        children: [
          AliceIcon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatLastSuccess(int seconds) {
  final value = DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
    isUtc: true,
  ).toLocal();
  return '${value.day}/${value.month}/${value.year} '
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}

String _safeActionError(Object error) {
  final message = error.toString().replaceAll(
    RegExp(r'authorization:\s*[^\n]+', caseSensitive: false),
    'Authorization: [REDACTED]',
  );
  return message.length <= 240 ? message : '${message.substring(0, 240)}…';
}
