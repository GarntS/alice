import 'dart:async';

import 'package:flutter/widgets.dart';

int _tick = 0;

class ProbeRoot extends StatefulWidget {
  const ProbeRoot({super.key});

  @override
  State<ProbeRoot> createState() => _ProbeRootState();
}

class _ProbeRootState extends State<ProbeRoot> {
  Timer? _timer;
  int _viewCount = 0;

  @override
  void initState() {
    super.initState();
    debugPrint('PROBE dart main started');
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      debugPrint('PROBE heartbeat ${++_tick} views='
          '${WidgetsBinding.instance.platformDispatcher.views.map((v) => v.viewId).toList()}');
    });
    _viewCount = WidgetsBinding.instance.platformDispatcher.views.length;
    WidgetsBinding.instance.platformDispatcher.onMetricsChanged = () {
      final count = WidgetsBinding.instance.platformDispatcher.views.length;
      debugPrint('PROBE metrics-changed count=$count');
      if (mounted) setState(() => _viewCount = count);
    };
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.platformDispatcher.onMetricsChanged = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final views = WidgetsBinding.instance.platformDispatcher.views.toList();
    debugPrint('PROBE build count=$_viewCount '
        'views=${views.map((v) => v.viewId).toList()}');
    return ViewCollection(
      views: views
          .map((v) => View(
                view: v,
                child: ColoredBox(
                  color: v.viewId.isEven
                      ? const Color(0xFF225522)
                      : const Color(0xFF552222),
                ),
              ))
          .toList(),
    );
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runWidget(const ProbeRoot());
}
