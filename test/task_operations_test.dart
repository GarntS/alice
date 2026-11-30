import 'package:alicebar/task_operations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'overlapping edits and completion-specific gating derive from tickets',
    () async {
      final ops = TaskOperations();
      final a = ops.begin('a', TaskOperationKind.edit);
      final b = ops.begin('a', TaskOperationKind.edit);
      expect(ops.isPending('a'), isTrue);
      expect(ops.isCompletionPending('a'), isFalse);
      final c = ops.begin('a', TaskOperationKind.completion);
      expect(ops.isCompletionPending('a'), isTrue);
      var idle = false;
      final wait = ops.waitUntilIdle('a').then((_) => idle = true);
      ops.finish(a);
      ops.finish(c);
      await Future<void>.value();
      expect(idle, isFalse);
      expect(ops.isCompletionPending('a'), isFalse);
      ops.finish(b);
      await wait;
      expect(ops.isPending('a'), isFalse);
    },
  );

  test('work added after a wakeup keeps all waiters waiting', () async {
    final ops = TaskOperations();
    final old = ops.begin('a', TaskOperationKind.edit);
    var released = 0;
    final waits = [
      for (var i = 0; i < 2; i++)
        ops.waitUntilIdle('a').then((_) => released++),
    ];
    ops.finish(old);
    final newer = ops.begin('a', TaskOperationKind.edit);
    ops.finish(old);
    await Future<void>.value();
    expect(released, 0);
    expect(ops.isPending('a'), isTrue);
    ops.finish(newer);
    await Future.wait(waits);
    expect(released, 2);
  });

  test(
    'missing rows detach only completion; stale finish leaves new tickets',
    () async {
      final ops = TaskOperations();
      final old = ops.begin('a', TaskOperationKind.completion);
      final edit = ops.begin('a', TaskOperationKind.edit);
      ops.detachCompletionForMissingTasks({});
      expect(ops.isCompletionPending('a'), isFalse);
      expect(ops.isPending('a'), isTrue);
      final newer = ops.begin('a', TaskOperationKind.completion);
      ops.finish(old);
      expect(ops.isCompletionPending('a'), isTrue);
      ops.finish(edit);
      ops.detachCompletionForMissingTasks({'a'});
      expect(ops.isPending('a'), isTrue);
      ops.finish(newer);
      await ops.waitUntilIdle('a');
    },
  );

  test(
    'detachment and disposal release waiters without cancelling futures',
    () async {
      final ops = TaskOperations();
      final completion = ops.begin('a', TaskOperationKind.completion);
      final missing = ops.waitUntilIdle('a');
      ops.detachCompletionForMissingTasks({});
      await missing;
      final edit = ops.begin('b', TaskOperationKind.edit);
      final waiting = ops.waitUntilIdle('b');
      ops.dispose();
      await waiting;
      ops.finish(completion);
      ops.finish(edit);
      ops.dispose();
      await ops.waitUntilIdle('b');
      expect(() => ops.begin('c', TaskOperationKind.edit), throwsStateError);
    },
  );
}
