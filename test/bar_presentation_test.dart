import 'package:alicebar/app.dart';
import 'package:alicebar/panel_controller.dart';
import 'package:alicebar/rust_gen/api.dart' as frb;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('barPresentationsFromLifecycle', () {
    test('pairs view IDs with generations', () {
      final presentations = barPresentationsFromLifecycle(
        frb.BarViewLifecycle(
          viewIds: Int64List.fromList([0, 3]),
          generations: Int64List.fromList([5, 6]),
        ),
      );
      expect(presentations, {0: 5, 3: 6});
    });

    test('drops non-positive generations and never publishes them', () {
      final presentations = barPresentationsFromLifecycle(
        frb.BarViewLifecycle(
          viewIds: Int64List.fromList([0, 1, 2]),
          generations: Int64List.fromList([0, -1, 9]),
        ),
      );
      expect(presentations, {2: 9});
    });

    test('tolerates mismatched lengths defensively', () {
      final presentations = barPresentationsFromLifecycle(
        frb.BarViewLifecycle(
          viewIds: Int64List.fromList([0, 1, 2]),
          generations: Int64List.fromList([4, 5]),
        ),
      );
      expect(presentations, {0: 4, 1: 5});
    });

    test('zero-output state publishes an empty set', () {
      expect(
        barPresentationsFromLifecycle(
          frb.BarViewLifecycle(
            viewIds: Int64List(0),
            generations: Int64List(0),
          ),
        ),
        isEmpty,
      );
    });
  });

  group('panelSourceIsStale', () {
    const anchor = PanelAnchor(
      sourceViewId: 0,
      sourceGeneration: 5,
      globalPosition: Offset(10, 20),
      alignment: PanelAlignment.right,
    );

    test('not stale while the same presentation is published', () {
      expect(panelSourceIsStale(anchor, {0: 5}), isFalse);
    });

    test('stale when the source presentation disappears', () {
      expect(panelSourceIsStale(anchor, {}), isTrue);
    });

    test('stale when a reused view ID gets a new generation', () {
      expect(panelSourceIsStale(anchor, {0: 6}), isTrue);
    });

    test(
      'panel-origin anchors (generation 0) are left to native validation',
      () {
        const panelAnchor = PanelAnchor(
          sourceViewId: 4,
          globalPosition: Offset(10, 20),
          alignment: PanelAlignment.right,
        );
        expect(panelSourceIsStale(panelAnchor, {4: 2}), isFalse);
        expect(panelSourceIsStale(panelAnchor, {}), isFalse);
      },
    );

    test('no open panel is never stale', () {
      expect(panelSourceIsStale(null, {}), isFalse);
    });
  });

  test(
    'anchors from different generations address different presentations',
    () {
      const first = PanelAnchor(
        sourceViewId: 0,
        sourceGeneration: 5,
        globalPosition: Offset(10, 20),
        alignment: PanelAlignment.right,
      );
      const second = PanelAnchor(
        sourceViewId: 0,
        sourceGeneration: 6,
        globalPosition: Offset(10, 20),
        alignment: PanelAlignment.right,
      );
      expect(first.isSamePresentation(second), isFalse);
      expect(first.isSamePresentation(first), isTrue);
    },
  );
}
