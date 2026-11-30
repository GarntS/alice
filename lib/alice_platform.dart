import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:material_ui/material_ui.dart' show Color, ThemeMode;
import 'package:flutter/services.dart';

import 'alice_config.dart';
import 'rust_gen/bluetooth/prompt.dart';
import 'rust_gen/caldav/models.dart';
import 'rust_gen/state.dart';
import 'rust_gen/tray.dart';
import 'rust_gen/tray_menu_service.dart';
import 'panel_controller.dart';
import 'tray_anchor.dart';

// frb-generated bindings.
import 'rust_gen/api.dart' as frb;
// config.dart defines frb.ThemeMode which shadows Flutter's ThemeMode;
// aliased to avoid the conflict.
import 'rust_gen/config.dart' as frb_config;
export 'rust_gen/frb_generated.dart' show RustLib;

const _methodChannelName = 'alice/platform';

/// Platform adapter backed by flutter_rust_bridge for data operations and the
/// existing method channel for the two GTK layer-shell commands (showPanel /
/// hidePanel) that still live in C++.
class AlicePlatform {
  AlicePlatform({MethodChannel? methodChannel})
    : _methodChannel = methodChannel ?? const MethodChannel(_methodChannelName);

  final MethodChannel _methodChannel;
  final Map<String, Uint8List> _trayIconCache = <String, Uint8List>{};

  // ---------------------------------------------------------------------------
  // Streaming APIs
  // ---------------------------------------------------------------------------

  Stream<BarSnapshot> watchBarSnapshots() {
    return frb.watchBarSnapshots().map(_stabiliseIcons);
  }

  Stream<AlicePanel?> watchPanelType() {
    return frb.watchPanelCommands().map(
      (cmd) => cmd == null ? null : alicePanelFromId(cmd.panelId),
    );
  }

  // ---------------------------------------------------------------------------
  // One-shot calls (frb)
  // ---------------------------------------------------------------------------

  Future<AliceConfig> loadConfig() async {
    return mapConfigForTesting(await frb.loadConfig());
  }

  Future<void> sendMediaAction(String action) {
    return frb.sendMediaAction(action: action);
  }

  Future<void> seekMedia(int positionMicros) {
    return frb.seekMedia(positionMicros: positionMicros);
  }

  Future<void> focusWorkspace(String label) {
    return frb.focusWorkspace(label: label);
  }

  Future<TrayActionOutcome> sendTrayAction(
    TrayItemSnapshot item, {
    required String action,
    int x = 0,
    int y = 0,
  }) {
    return frb.sendTrayAction(
      serviceName: item.serviceName,
      objectPath: item.objectPath,
      action: action,
      x: x,
      y: y,
    );
  }

  Future<BigInt> beginTrayMenuRequest() => frb.beginTrayMenuRequest();

  Future<TrayMenuSnapshot> loadTrayMenu(
    BigInt requestId,
    TrayItemSnapshot item,
  ) => frb.loadTrayMenu(
    requestId: requestId,
    serviceName: item.serviceName,
    objectPath: item.objectPath,
  );

  Future<TrayMenuUpdate> refreshTrayMenu(BigInt requestId, {int? submenuId}) =>
      frb.refreshTrayMenu(requestId: requestId, submenuId: submenuId);

  Future<TrayActionOutcome> selectTrayMenu(
    BigInt requestId,
    TrayMenuSelection selection, {
    required int x,
    required int y,
    required int timestamp,
  }) => frb.selectTrayMenu(
    requestId: requestId,
    selection: selection,
    x: x,
    y: y,
    timestamp: timestamp,
  );

  Future<void> cancelTrayMenu(BigInt requestId) =>
      frb.cancelTrayMenu(requestId: requestId);

  Future<void> executePowerAction(String action) {
    return frb.executePowerAction(action: action);
  }

  Future<bool> requestBluetoothScan() => frb.requestBluetoothScan();

  Future<bool> connectBluetoothDevice(String address) =>
      frb.connectBluetoothDevice(address: address);

  Future<bool> disconnectBluetoothDevice(String address) =>
      frb.disconnectBluetoothDevice(address: address);

  Future<bool> respondToBluetoothPrompt(
    String token,
    PromptResponse response,
  ) => frb.respondToBluetoothPrompt(token: token, response: response);

  Future<bool> requestCalDavRefresh() => frb.requestCaldavRefresh();

  Future<void> setCalDavTaskCompleted(
    TaskResourceIdentity identity,
    bool completed,
  ) => frb.setCaldavTaskCompleted(identity: identity, completed: completed);

  Future<void> editCalDavTask(
    TaskResourceIdentity identity, {
    String? title,
    TaskPriority? priority,
    String? dueDate,
  }) => frb.editCaldavTask(
    identity: identity,
    title: title,
    priority: priority,
    dueDate: dueDate,
  );

  Future<void> dismissNotification(int id) => frb.dismissNotification(id: id);

  Future<void> dismissAllNotifications() => frb.dismissAllNotifications();

  Future<void> markNotificationRead(int id) => frb.markNotificationRead(id: id);

  Future<void> markAllNotificationsRead(
    List<NotificationSnapshot> notifications,
  ) async {
    for (final n in notifications.where((n) => !n.isRead)) {
      await frb.markNotificationRead(id: n.id);
    }
  }

  Future<void> invokeNotificationAction(int id, String actionKey) =>
      frb.invokeNotificationAction(id: id, actionKey: actionKey);

  // ---------------------------------------------------------------------------
  // Panel geometry commands — handled by C++ GTK layer-shell code
  // ---------------------------------------------------------------------------

  Future<TrayResolvedAnchor> resolveTrayAnchor(PanelAnchor anchor) async {
    final data = await _methodChannel
        .invokeMapMethod<String, dynamic>('resolveTrayAnchor', {
          'viewId': anchor.sourceViewId,
          'sourceGeneration': anchor.sourceGeneration,
          'x': anchor.globalPosition.dx,
          'y': anchor.globalPosition.dy,
        });
    if (data == null) throw StateError('Source tray monitor unavailable');
    return TrayResolvedAnchor.fromMap(data);
  }

  Future<void> showPanel(
    String panelId, {
    int sourceViewId = 0,
    int sourceGeneration = 0,
    int requestId = 0,
    required double anchorX,
    required double anchorY,
    required String alignment,
    required double width,
    required double height,
    required bool includeTrayIconBytes,
    required int panelTopGapPx,
  }) {
    return _methodChannel.invokeMethod<void>('showPanel', <String, Object?>{
      'panelId': panelId,
      'requestId': requestId,
      'sourceViewId': sourceViewId,
      'sourceGeneration': sourceGeneration,
      'anchorX': anchorX,
      'anchorY': anchorY,
      'alignment': alignment,
      'width': width,
      'height': height,
      'includeTrayIconBytes': includeTrayIconBytes,
      'panelTopGapPx': panelTopGapPx,
    });
  }

  Future<void> hidePanel({int? requestId, int? closedRequestId}) {
    return _methodChannel.invokeMethod<void>('hidePanel', {
      if (requestId != null) 'requestId': requestId,
      if (closedRequestId != null) 'closedRequestId': closedRequestId,
    });
  }

  Future<int> showNotificationPopups({required int panelTopGapPx}) async {
    final viewId = await _methodChannel.invokeMethod<int>(
      'showNotificationPopups',
      <String, Object?>{'panelTopGapPx': panelTopGapPx},
    );
    return viewId ?? -1;
  }

  Future<void> hideNotificationPopups() {
    return _methodChannel.invokeMethod<void>('hideNotificationPopups');
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Rewrites tray icon bytes in each snapshot with stable (cached) references
  /// so that identical PNG data doesn't trigger unnecessary widget rebuilds.
  BarSnapshot _stabiliseIcons(BarSnapshot snapshot) {
    final activeTrayKeys = <String>{};
    final stableItems = snapshot.trayItems.map((item) {
      final key = '${item.serviceName}|${item.objectPath}';
      activeTrayKeys.add(key);
      final stableBytes = _stableTrayIconBytes(key, item.iconPngBytes);
      if (identical(stableBytes, item.iconPngBytes)) return item;
      return TrayItemSnapshot(
        id: item.id,
        label: item.label,
        serviceName: item.serviceName,
        objectPath: item.objectPath,
        iconPngBytes: stableBytes,
        status: item.status,
        itemIsMenu: item.itemIsMenu,
        menuPath: item.menuPath,
        activate: item.activate,
        secondaryActivate: item.secondaryActivate,
        contextMenu: item.contextMenu,
      );
    }).toList();
    _trayIconCache.removeWhere((key, _) => !activeTrayKeys.contains(key));

    if (identical(stableItems, snapshot.trayItems)) return snapshot;
    return BarSnapshot(
      workspaces: snapshot.workspaces,
      media: snapshot.media,
      memoryUsagePercent: snapshot.memoryUsagePercent,
      cpuUsageCores: snapshot.cpuUsageCores,
      bluetooth: snapshot.bluetooth,
      network: snapshot.network,
      clock: snapshot.clock,
      weather: snapshot.weather,
      battery: snapshot.battery,
      trayItems: stableItems,
      notifications: snapshot.notifications,
      tasks: snapshot.tasks,
      caldavSyncState: snapshot.caldavSyncState,
    );
  }

  @visibleForTesting
  AliceConfig mapConfigForTesting(frb.AliceUiConfig r) {
    return AliceConfig(
      themeMode: switch (r.themeMode) {
        frb_config.ThemeMode.light => ThemeMode.light,
        frb_config.ThemeMode.dark => ThemeMode.dark,
        frb_config.ThemeMode.system => ThemeMode.system,
      },
      accentColor: _colorFromHex(r.accentColor),
      transparentTopBar: r.transparentTopBar,
      useDuotoneIcons: r.useDuotoneIcons,
      useAccentOnIcons: r.useAccentOnIcons,
      maxVisibleTrayItems: r.maxVisibleTrayItems,
      localTimeZoneLabel: r.localTimeZoneLabel,
      timeZones: r.timeZones
          .map(
            (tz) =>
                TimeZoneConfig(label: tz.label, offsetHours: tz.offsetHours),
          )
          .toList(),
      powerCommands: PowerCommandConfig(
        lock: r.powerCommands.lock,
        lockAndSuspend: r.powerCommands.lockAndSuspend,
        restart: r.powerCommands.restart,
        poweroff: r.powerCommands.poweroff,
      ),
      panelTopGapPx: r.panelTopGapPx,
      notifications: NotificationConfig(
        sound: NotificationSoundConfig(
          enable: r.notifications.sound.enable,
          file: r.notifications.sound.file,
          volume: r.notifications.sound.volume,
        ),
        defaultTimeoutMs: r.notifications.defaultTimeoutMs,
        showNotificationPopup: r.notifications.showNotificationPopup,
        notificationDisplayTimeMs: r.notifications.notificationDisplayTimeMs,
        expireCriticalNotifications:
            r.notifications.expireCriticalNotifications,
      ),
      weather: WeatherConfig(
        enable: r.weather.enable,
        pirateWeatherKey: r.weather.pirateWeatherKey,
        forecastLat: r.weather.forecastLat,
        forecastLong: r.weather.forecastLong,
        forecastLanguage: r.weather.forecastLanguage,
        forecastUnits: r.weather.forecastUnits,
        refreshInterval: r.weather.refreshInterval,
        locationLabel: r.weather.locationLabel,
      ),
      battery: BatteryConfig(
        enable: r.battery.enable,
        deviceName: r.battery.deviceName,
      ),
      calendar: r.calendar == null
          ? null
          : CalendarConfig(
              calendars: List.unmodifiable(
                r.calendar!.calendars
                    .map(
                      (entry) => CalendarEntryConfig(
                        id: entry.id,
                        type: entry.entryType,
                        color: entry.color,
                        pollIntervalSecs: entry.pollIntervalSecs,
                        notifyForEvents: entry.notifyForEvents,
                      ),
                    )
                    .toList(),
              ),
            ),
      caldav: r.caldav == null
          ? null
          : CalDavConfig(
              principalUrl: r.caldav!.principalUrl,
              allowHttp: r.caldav!.allowHttp,
              username: r.caldav!.username,
              collectionHrefs: List.unmodifiable(r.caldav!.collectionHrefs),
              pollIntervalSecs: r.caldav!.pollIntervalSecs,
              caCertificatePath: r.caldav!.caCertificatePath,
            ),
    );
  }

  Color _colorFromHex(String value) {
    final normalized = value.replaceFirst('#', '');
    final hex = normalized.length == 6 ? 'FF$normalized' : normalized;
    final colorValue = int.tryParse(hex, radix: 16) ?? 0xFF4C956C;
    return Color(colorValue);
  }

  Uint8List? _stableTrayIconBytes(String key, Uint8List? next) {
    final cached = _trayIconCache[key];
    if (next == null) return cached;
    if (cached != null && listEquals(cached, next)) return cached;
    _trayIconCache[key] = next;
    return next;
  }
}
