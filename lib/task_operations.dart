import 'dart:async';

enum TaskOperationKind { completion, edit }

/// Identity-owned membership, not a callback future or a cancellation handle.
class TaskOperationTicket {
  TaskOperationTicket._(this._href, this._kind);

  final String _href;
  final TaskOperationKind _kind;
}

/// Panel-local in-flight membership. Register before invoking a callback and
/// finish that exact ticket in finally; errors remain owned by the caller.
/// Missing rows detach only completion tickets. Late/duplicate finishes cannot
/// remove newer work. Disposal releases waiters but does not cancel submitted
/// writes; resumed callers must check their own mounted/lifecycle state.
class TaskOperations {
  final _tickets = <String, Set<TaskOperationTicket>>{};
  final _changes = <String, Completer<void>>{};
  bool _disposed = false;

  TaskOperationTicket begin(String href, TaskOperationKind kind) {
    if (_disposed) throw StateError('Task operations are disposed');
    final ticket = TaskOperationTicket._(href, kind);
    (_tickets[href] ??= {}).add(ticket);
    return ticket;
  }

  bool isPending(String href) => _tickets[href]?.isNotEmpty ?? false;

  bool isCompletionPending(String href) =>
      _tickets[href]?.any((t) => t._kind == TaskOperationKind.completion) ??
      false;

  void finish(TaskOperationTicket ticket) {
    final tickets = _tickets[ticket._href];
    if (tickets == null || !tickets.remove(ticket)) return;
    if (tickets.isEmpty) _tickets.remove(ticket._href);
    _notify(ticket._href);
  }

  Future<void> waitUntilIdle(String href) async {
    while (!_disposed && isPending(href)) {
      // No await between membership inspection and signal registration.
      await (_changes[href] ??= Completer<void>()).future;
    }
  }

  void detachCompletionForMissingTasks(Set<String> presentHrefs) {
    for (final href in _tickets.keys.toList()) {
      if (presentHrefs.contains(href)) continue;
      final tickets = _tickets[href]!;
      final before = tickets.length;
      tickets.removeWhere((t) => t._kind == TaskOperationKind.completion);
      if (tickets.isEmpty) _tickets.remove(href);
      if (before != tickets.length) _notify(href);
    }
  }

  void _notify(String href) => _changes.remove(href)?.complete();

  void dispose() {
    _disposed = true;
    _tickets.clear();
    for (final signal in _changes.values) {
      signal.complete();
    }
    _changes.clear();
  }
}
