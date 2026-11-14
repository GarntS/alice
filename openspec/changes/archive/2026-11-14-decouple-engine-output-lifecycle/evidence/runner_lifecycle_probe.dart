import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const MethodChannel _channel = MethodChannel('alice/platform');

int _tick = 0;

class LifecycleProbe extends StatefulWidget {
  const LifecycleProbe({super.key});

  @override
  State<LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<LifecycleProbe> {
  Timer? _heartbeat;

  int? _envInt(String name) => int.tryParse(Platform.environment[name] ?? '');

  @override
  void initState() {
    super.initState();
    debugPrint('RUNNER-PROBE dart started');
    _heartbeat = Timer.periodic(const Duration(seconds: 1), (_) {
      debugPrint(
        'RUNNER-PROBE heartbeat ${++_tick} views='
        '${WidgetsBinding.instance.platformDispatcher.views.map((v) => v.viewId).toList()}',
      );
    });
    WidgetsBinding.instance.platformDispatcher.onMetricsChanged = () {
      final count = WidgetsBinding.instance.platformDispatcher.views.length;
      debugPrint('RUNNER-PROBE metrics-changed count=$count');
      if (mounted) setState(() {});
    };

    Timer(const Duration(seconds: 3), () => _checkAnchor('initial'));
    Timer(const Duration(seconds: 5), _openPanel);
    final stale = _envInt('PROBE_STALE_GENERATION');
    if (stale != null) {
      Timer(const Duration(milliseconds: 14000), () => _checkAnchor('stale'));
    }
    final quitAfter = _envInt('PROBE_QUIT_AFTER_MS') ?? 18000;
    Timer(Duration(milliseconds: quitAfter), () async {
      debugPrint('RUNNER-PROBE requesting explicit quit');
      try {
        await _channel.invokeMethod<void>('quit');
        debugPrint('RUNNER-PROBE quit response received');
      } catch (error) {
        debugPrint('RUNNER-PROBE quit failed: $error');
      }
    });
  }

  int _generationFor(String phase) {
    final name = phase == 'initial'
        ? 'PROBE_VALID_GENERATION'
        : 'PROBE_STALE_GENERATION';
    return _envInt(name) ?? 0;
  }

  Future<void> _checkAnchor(String phase) async {
    final generation = _generationFor(phase);
    if (generation == 0) {
      debugPrint('RUNNER-PROBE $phase anchor skipped (no generation)');
      return;
    }
    try {
      final resolved = await _channel.invokeMapMethod<String, dynamic>(
        'resolveTrayAnchor',
        <String, Object?>{
          'viewId': 0,
          'sourceGeneration': generation,
          'x': 10.0,
          'y': 10.0,
        },
      );
      debugPrint(
        'RUNNER-PROBE $phase anchor accepted gen=$generation '
        'screen=${resolved?['screenX']},${resolved?['screenY']} '
        'sourceGeneration=${resolved?['sourceGeneration']}',
      );
    } on PlatformException catch (error) {
      debugPrint(
        'RUNNER-PROBE $phase anchor rejected gen=$generation '
        'code=${error.code}',
      );
    }
  }

  Future<void> _openPanel() async {
    final generation = _envInt('PROBE_VALID_GENERATION') ?? 0;
    if (generation == 0) return;
    try {
      await _channel.invokeMethod<void>('showPanel', <String, Object?>{
        'panelId': 'media',
        'requestId': 1,
        'sourceViewId': 0,
        'sourceGeneration': generation,
        'anchorX': 10.0,
        'anchorY': 44.0,
        'alignment': 'right',
        'width': 320.0,
        'height': 200.0,
        'includeTrayIconBytes': false,
        'panelTopGapPx': 8,
      });
      debugPrint('RUNNER-PROBE showPanel accepted gen=$generation');
    } on PlatformException catch (error) {
      debugPrint(
        'RUNNER-PROBE showPanel rejected gen=$generation '
        'code=${error.code}',
      );
      return;
    }
    if (Platform.environment['PROBE_SKIP_HIDE'] == '1') {
      debugPrint('RUNNER-PROBE leaving panel open for retirement test');
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    try {
      await _channel.invokeMethod<void>('hidePanel', <String, Object?>{
        'requestId': 2,
      });
      debugPrint('RUNNER-PROBE hidePanel sent');
    } catch (error) {
      debugPrint('RUNNER-PROBE hidePanel failed: $error');
    }
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    WidgetsBinding.instance.platformDispatcher.onMetricsChanged = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final views = WidgetsBinding.instance.platformDispatcher.views.toList();
    return ViewCollection(
      views: views
          .map(
            (view) => View(
              view: view,
              child: ColoredBox(
                color: view.viewId.isEven
                    ? const Color(0xFF225522)
                    : const Color(0xFF552222),
              ),
            ),
          )
          .toList(),
    );
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runWidget(const LifecycleProbe());
}
