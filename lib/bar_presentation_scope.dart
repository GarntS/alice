import 'package:flutter/widgets.dart';

/// Exposes the active bar presentation generation to descendants that build
/// panel anchors.
///
/// Native bar identities are `(viewId, generation)` pairs because the immortal
/// implicit view can be re-bound to a different output without changing its
/// view ID. Anchors created outside a bar subtree (panels) read generation 0,
/// which native code resolves through the panel's source presentation.
class BarPresentationScope extends InheritedWidget {
  const BarPresentationScope({
    super.key,
    required this.generation,
    required super.child,
  });

  final int generation;

  static int generationOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<BarPresentationScope>()
          ?.generation ??
      0;

  @override
  bool updateShouldNotify(BarPresentationScope oldWidget) =>
      oldWidget.generation != generation;
}
