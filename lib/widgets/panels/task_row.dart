import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust_gen/caldav/models.dart';
import '../../task_dates.dart';
import '../alice_icon.dart';
import 'task_edit.dart';
import 'task_panel_model.dart';

class CalDavTaskRow extends StatefulWidget {
  const CalDavTaskRow({
    super.key,
    required this.task,
    required this.completed,
    required this.pending,
    required this.onChanged,
    this.expanded = false,
    this.onExpand,
    this.draft,
    this.onTitleStart,
    this.onTitleCommit,
    this.onTitleCancel,
    this.onEdit,
    this.now,
  });
  final NormalizedTask task;
  final bool completed;
  final bool pending;
  final ValueChanged<bool>? onChanged;
  final bool expanded;
  final VoidCallback? onExpand;
  final TaskTitleDraft? draft;
  final VoidCallback? onTitleStart;
  final VoidCallback? onTitleCommit;
  final VoidCallback? onTitleCancel;
  final Future<void> Function(TaskEdit)? onEdit;
  final DateTime? now;

  @override
  State<CalDavTaskRow> createState() => _CalDavTaskRowState();
}

class _CalDavTaskRowState extends State<CalDavTaskRow> {
  final FocusNode _expandFocus = FocusNode();
  @override
  void initState() {
    super.initState();
    widget.draft?.focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(CalDavTaskRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft) {
      oldWidget.draft?.focus.removeListener(_focusChanged);
      widget.draft?.focus.addListener(_focusChanged);
    }
  }

  void _focusChanged() {
    if (!(widget.draft?.focus.hasFocus ?? false) &&
        (widget.draft?.editing ?? false)) {
      widget.onTitleCommit?.call();
    }
  }

  @override
  void dispose() {
    widget.draft?.focus.removeListener(_focusChanged);
    _expandFocus.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = widget.now ?? DateTime.now();
    final initial = parseTaskDueDate(widget.task.dueDate) ?? taskLocalDay(now);
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted || selected == null) return;
    final date = formatTaskDateKey(selected);
    if (date != widget.task.dueDate)
      await widget.onEdit?.call(TaskEdit(dueDate: date));
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final href = task.identity.resourceHref;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final foreground = theme.colorScheme.onSurface.withValues(
      alpha: widget.completed ? 0.45 : 1,
    );
    final priorityColor = taskPriorityColor(
      context,
      task.priority,
    ).withValues(alpha: widget.completed ? 0.55 : 1);
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w500,
      decoration: widget.completed ? TextDecoration.lineThrough : null,
    );
    final draft = widget.draft;
    final due = parseTaskDueDate(task.dueDate);
    final transition = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Semantics(
      label:
          '${task.title}, ${task.collectionName}, ${taskPriorityLabel(task.priority)}',
      container: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: widget.onExpand,
        child: Padding(
          key: ValueKey('task-row-$href'),
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 34,
                height: 36,
                child: widget.pending
                    ? const Padding(
                        padding: EdgeInsets.all(10),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Checkbox(
                        key: ValueKey('task-checkbox-$href'),
                        side: BorderSide(width: 1.15, color: priorityColor),
                        value: widget.completed,
                        onChanged: widget.onChanged == null
                            ? null
                            : (value) =>
                                  widget.onChanged!(value ?? widget.completed),
                        semanticLabel: widget.completed
                            ? 'Mark ${task.title} incomplete'
                            : 'Mark ${task.title} complete',
                      ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: InkWell(
                  onTap: widget.onExpand,
                  child: _TaskAnimatedSize(
                    key: ValueKey('task-expansion-$href'),
                    duration: transition,
                    curve: Curves.easeInOutCubic,
                    alignment: Alignment.topLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.expanded && draft != null && draft.editing)
                          Focus(
                            onKeyEvent: (_, event) {
                              if (event is KeyDownEvent &&
                                  event.logicalKey ==
                                      LogicalKeyboardKey.escape) {
                                widget.onTitleCancel?.call();
                                return KeyEventResult.handled;
                              }
                              if (event is KeyDownEvent &&
                                  (event.logicalKey ==
                                          LogicalKeyboardKey.enter ||
                                      event.logicalKey ==
                                          LogicalKeyboardKey.numpadEnter)) {
                                widget.onTitleCommit?.call();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: TextField(
                              key: ValueKey('task-title-editor-$href'),
                              controller: draft.controller,
                              focusNode: draft.focus,
                              readOnly: widget.pending,
                              style: titleStyle,
                              maxLines: null,
                              textInputAction: TextInputAction.done,
                              decoration: InputDecoration(
                                isDense: true,
                                isCollapsed: true,
                                filled: false,
                                contentPadding: EdgeInsets.zero,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                errorBorder: InputBorder.none,
                                focusedErrorBorder: InputBorder.none,
                                suffixIconConstraints:
                                    const BoxConstraints.tightFor(
                                      width: 16,
                                      height: 16,
                                    ),
                                errorText: draft.error,
                                suffixIcon: const AliceIcon(
                                  AliceIcons.pencil,
                                  size: 12,
                                ),
                              ),
                              onSubmitted: (_) => widget.onTitleCommit?.call(),
                            ),
                          )
                        else
                          InkWell(
                            onTap: widget.expanded
                                ? (widget.pending ? null : widget.onTitleStart)
                                : widget.onExpand,
                            child: _EditableLabel(
                              editable: widget.expanded,
                              reservePencilSpace: true,
                              pencilKey: ValueKey('task-title-pencil-$href'),
                              color: muted,
                              child: Text(
                                task.title,
                                key: ValueKey('task-title-$href'),
                                style: titleStyle,
                              ),
                            ),
                          ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            PopupMenuButton<TaskPriority>(
                              key: ValueKey('task-priority-editor-$href'),
                              enabled:
                                  widget.expanded &&
                                  !widget.pending &&
                                  widget.onEdit != null,
                              menuPadding: const EdgeInsets.symmetric(
                                vertical: 4,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 100,
                                maxWidth: 140,
                              ),
                              tooltip: 'Edit priority',
                              initialValue: task.priority,
                              onSelected: (priority) {
                                if (priority != task.priority)
                                  widget.onEdit!(TaskEdit(priority: priority));
                              },
                              itemBuilder: (_) => [
                                for (final priority in TaskPriority.values)
                                  PopupMenuItem(
                                    value: priority,
                                    height: 30,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    child: TaskPriorityChip(priority: priority),
                                  ),
                              ],
                              child: _EditableLabel(
                                editable:
                                    widget.expanded && widget.onEdit != null,
                                pencilKey: ValueKey(
                                  'task-priority-pencil-$href',
                                ),
                                color: muted,
                                child: TaskPriorityChip(
                                  priority: task.priority,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            AliceIcon(
                              AliceIcons.folder,
                              size: 12,
                              color: muted.withValues(
                                alpha: widget.completed ? 0.45 : 0.7,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: InkWell(
                                onTap: widget.expanded ? null : widget.onExpand,
                                child: Text(
                                  task.collectionName,
                                  key: ValueKey('task-source-$href'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: muted.withValues(
                                      alpha: widget.completed ? 0.55 : 0.8,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (widget.expanded) ...[
                              const SizedBox(width: 7),
                              Flexible(
                                flex: 3,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween(begin: 0, end: 1),
                                  duration: transition,
                                  curve: Curves.easeOutCubic,
                                  builder: (_, value, child) => Opacity(
                                    opacity: value,
                                    child: Transform.translate(
                                      offset: Offset(0, 3 * (1 - value)),
                                      child: child,
                                    ),
                                  ),
                                  child: InkWell(
                                    key: ValueKey('task-due-editor-$href'),
                                    onTap:
                                        widget.pending || widget.onEdit == null
                                        ? null
                                        : _pickDate,
                                    child: _EditableLabel(
                                      pencilKey: ValueKey(
                                        'task-due-pencil-$href',
                                      ),
                                      color: muted,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          AliceIcon(
                                            AliceIcons.calendar,
                                            key: ValueKey(
                                              'task-due-calendar-$href',
                                            ),
                                            size: 13,
                                            color: muted,
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              due == null
                                                  ? 'No due date'
                                                  : formatShortTaskDate(
                                                      due,
                                                      widget.now ??
                                                          DateTime.now(),
                                                    ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              semanticsLabel: due == null
                                                  ? 'No due date'
                                                  : 'Due ${formatShortTaskDate(due, widget.now ?? DateTime.now())}',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: muted.withValues(
                                                      alpha: widget.completed
                                                          ? 0.55
                                                          : 0.8,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.onExpand != null)
                IconButton(
                  key: ValueKey('task-expand-$href'),
                  focusNode: _expandFocus,
                  tooltip: widget.expanded ? 'Collapse task' : 'Expand task',
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: widget.onExpand,
                  icon: AnimatedRotation(
                    turns: widget.expanded ? 0.5 : 0,
                    duration: transition,
                    curve: Curves.easeInOutCubic,
                    child: AliceIcon(
                      AliceIcons.caretDown,
                      size: 14,
                      color: muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bypass AnimatedSize entirely for reduced motion: a zero-duration
/// AnimatedSize can dirty itself during layout on this Flutter version.
class _TaskAnimatedSize extends StatelessWidget {
  const _TaskAnimatedSize({
    super.key,
    required this.child,
    required this.duration,
    this.curve = Curves.easeOutCubic,
    this.alignment = Alignment.topLeft,
  });
  final Widget child;
  final Duration duration;
  final Curve curve;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => duration == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          curve: curve,
          alignment: alignment,
          child: child,
        );
}

/// Keep the affordance inside the field's existing hit target, not a second
/// button that could accidentally toggle expansion or submit twice.
class _EditableLabel extends StatelessWidget {
  const _EditableLabel({
    required this.child,
    required this.pencilKey,
    required this.color,
    this.editable = true,
    this.reservePencilSpace = false,
  });
  final Widget child;
  final Key pencilKey;
  final Color color;
  final bool editable;
  final bool reservePencilSpace;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: child),
      _TaskAnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: editable
            ? TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                builder: (_, value, child) => Opacity(
                  opacity: value,
                  child: Transform.scale(
                    scale: 0.8 + 0.2 * value,
                    child: child,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: ExcludeSemantics(
                    child: AliceIcon(
                      AliceIcons.pencil,
                      key: pencilKey,
                      size: 12,
                      color: color,
                    ),
                  ),
                ),
              )
            : reservePencilSpace
            ? const SizedBox(width: 16, height: 12)
            : const SizedBox.shrink(),
      ),
    ],
  );
}

class TaskPriorityChip extends StatelessWidget {
  const TaskPriorityChip({super.key, required this.priority});
  final TaskPriority priority;
  @override
  Widget build(BuildContext context) => Text(
    taskPriorityLabel(priority),
    key: ValueKey('task-priority-${priority.name}'),
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: taskPriorityColor(context, priority),
      fontWeight: FontWeight.w700,
    ),
  );
}

String taskPriorityLabel(TaskPriority priority) => switch (priority) {
  TaskPriority.doNow => 'Do Now',
  TaskPriority.urgent => 'Urgent',
  TaskPriority.high => 'High',
  TaskPriority.medium => 'Medium',
  TaskPriority.low => 'Low',
};
Color taskPriorityColor(BuildContext context, TaskPriority priority) =>
    switch (priority) {
      TaskPriority.doNow ||
      TaskPriority.urgent => Theme.of(context).colorScheme.error,
      TaskPriority.high => Colors.orange,
      TaskPriority.medium => Colors.green,
      TaskPriority.low => Colors.blue,
    };
