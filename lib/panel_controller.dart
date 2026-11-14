import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

enum AlicePanel {
  media('media'),
  bluetooth('bluetooth'),
  network('network'),
  clock('clock'),
  tasks('tasks'),
  weather('weather'),
  trayOverflow('trayOverflow'),
  trayMenu('trayMenu'),
  power('power'),
  notifications('notifications');

  const AlicePanel(this.id);

  final String id;
}

AlicePanel? alicePanelFromId(String? panelId) {
  for (final panel in AlicePanel.values) {
    if (panel.id == panelId) return panel;
  }
  return null;
}

enum PanelAlignment { center, right }

class PanelAnchor {
  const PanelAnchor({
    required this.globalPosition,
    required this.alignment,
    this.sourceViewId = 0,
    this.sourceGeneration = 0,
  });

  /// Native bar view that produced this output-local anchor.
  final int sourceViewId;

  /// Presentation generation of [sourceViewId]. 0 for anchors created outside
  /// a bar view (native resolves those through the panel's source bar).
  final int sourceGeneration;
  final Offset globalPosition;
  final PanelAlignment alignment;

  /// Whether both anchors address the same native presentation identity.
  bool isSamePresentation(PanelAnchor other) =>
      other.sourceViewId == sourceViewId &&
      other.sourceGeneration == sourceGeneration;
}

class PanelController extends ChangeNotifier {
  AlicePanel? _openPanel;
  PanelAnchor? _anchor;
  int _requestId = 0;
  int _lastClosedRequestId = 0;
  int get requestId => _requestId;
  int get lastClosedRequestId => _lastClosedRequestId;

  final Map<AlicePanel, ValueNotifier<bool>> _openNotifiers = {
    for (final panel in AlicePanel.values) panel: ValueNotifier(false),
  };

  AlicePanel? get openPanel => _openPanel;
  PanelAnchor? get anchor => _anchor;
  int? get sourceViewId => _anchor?.sourceViewId;
  int? get sourceGeneration => _anchor?.sourceGeneration;

  ValueListenable<bool> get mediaOpen => openListenable(AlicePanel.media);
  ValueListenable<bool> get bluetoothOpen =>
      openListenable(AlicePanel.bluetooth);
  ValueListenable<bool> get networkOpen => openListenable(AlicePanel.network);
  ValueListenable<bool> get clockOpen => openListenable(AlicePanel.clock);
  ValueListenable<bool> get tasksOpen => openListenable(AlicePanel.tasks);
  ValueListenable<bool> get weatherOpen => openListenable(AlicePanel.weather);
  ValueListenable<bool> get trayOverflowOpen =>
      openListenable(AlicePanel.trayOverflow);
  ValueListenable<bool> get trayMenuOpen => openListenable(AlicePanel.trayMenu);
  ValueListenable<bool> get notificationsOpen =>
      openListenable(AlicePanel.notifications);
  ValueListenable<bool> get powerOpen => openListenable(AlicePanel.power);

  ValueListenable<bool> openListenable(AlicePanel panel) =>
      _openNotifiers[panel]!;

  bool isOpen(AlicePanel panel) => _openPanel == panel;

  bool isOpenFor(AlicePanel panel, int viewId) =>
      _openPanel == panel && _anchor?.sourceViewId == viewId;

  void toggle(AlicePanel panel, PanelAnchor anchor) {
    final previous = _openPanel;
    _lastClosedRequestId = _requestId;
    _requestId++;
    if (_openPanel == panel &&
        _anchor != null &&
        _anchor!.isSamePresentation(anchor)) {
      _openPanel = null;
      _anchor = null;
      _notifyGranular(previous, null);
    } else {
      _openPanel = panel;
      _anchor = anchor;
      // Re-notify the same panel when its owning bar changes so every bar
      // recomputes source-specific feedback.
      if (previous == panel) {
        _notifyGranular(previous, null);
        _notifyGranular(null, panel);
      } else {
        _notifyGranular(previous, panel);
      }
    }
    notifyListeners();
  }

  void close() {
    if (_openPanel == null) {
      return;
    }

    final previous = _openPanel;
    _lastClosedRequestId = _requestId;
    _requestId++;
    _openPanel = null;
    _anchor = null;
    _notifyGranular(previous, null);
    notifyListeners();
  }

  void _notifyGranular(AlicePanel? previous, AlicePanel? next) {
    if (previous == next) return;
    if (previous != null) _setOpen(previous, false);
    if (next != null) _setOpen(next, true);
  }

  void _setOpen(AlicePanel panel, bool value) {
    final notifier = _openNotifiers[panel]!;
    if (notifier.value != value) notifier.value = value;
  }

  @override
  void dispose() {
    for (final notifier in _openNotifiers.values) {
      notifier.dispose();
    }
    super.dispose();
  }
}
