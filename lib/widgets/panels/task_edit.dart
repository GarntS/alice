import 'package:material_ui/material_ui.dart';
import '../../rust_gen/caldav/models.dart';

/// Absent fields are unchanged; date clearing cannot be represented.
class TaskEdit {
  const TaskEdit({this.title, this.priority, this.dueDate});
  final String? title;
  final TaskPriority? priority;
  final String? dueDate;
}

typedef TaskEditCallback =
    Future<void> Function(TaskResourceIdentity identity, TaskEdit edit);

/// Panel-owned so drafts survive row regrouping and failed writes.
class TaskTitleDraft {
  TaskTitleDraft(String title)
    : baseline = title,
      controller = TextEditingController(text: title);
  final TextEditingController controller;
  final FocusNode focus = FocusNode();
  String baseline;
  String? error;
  String? submitting;
  bool editing = false;
  void dispose() {
    controller.dispose();
    focus.dispose();
  }
}
