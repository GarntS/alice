//! Tokio async runtime: drives all event subscriptions and snapshot streaming.

use std::sync::{Arc, Mutex, OnceLock};

use crate::frb_generated::StreamSink;
use tokio::sync::mpsc;

use crate::api::{BarViewLifecycle, PanelCommand};
use crate::state::BarSnapshot;

// ---------------------------------------------------------------------------
// Shared tokio handle (used by sync API helpers to spawn async tasks)
// ---------------------------------------------------------------------------

static TOKIO_HANDLE: OnceLock<tokio::runtime::Handle> = OnceLock::new();

pub(crate) fn tokio_handle() -> Option<tokio::runtime::Handle> {
    TOKIO_HANDLE.get().cloned()
}

// ---------------------------------------------------------------------------
// Panel command sink (panel process only)
// ---------------------------------------------------------------------------

static PANEL_SINK: OnceLock<Mutex<Option<StreamSink<Option<PanelCommand>>>>> = OnceLock::new();
/// Retained bar presentation identities: (view_id, generation).
static BAR_PRESENTATIONS: OnceLock<Mutex<Vec<(i64, i64)>>> = OnceLock::new();
static BAR_VIEW_LIFECYCLE_SINK: OnceLock<Mutex<Option<StreamSink<BarViewLifecycle>>>> =
    OnceLock::new();

pub fn set_panel_command_sink(sink: StreamSink<Option<PanelCommand>>) {
    let cell = PANEL_SINK.get_or_init(|| Mutex::new(None));
    if let Ok(mut guard) = cell.lock() {
        *guard = Some(sink);
    }
}

// Mirrors the fixed C FFI panel command payload in lib.rs.
#[allow(clippy::too_many_arguments)]
pub fn push_panel_show(
    request_id: u32,
    panel_id: String,
    view_id: i64,
    include_icon_bytes: bool,
    anchor_x: f64,
    anchor_y: f64,
    width: f64,
    height: f64,
) {
    if let Some(cell) = PANEL_SINK.get()
        && let Ok(guard) = cell.lock()
        && let Some(sink) = guard.as_ref()
    {
        let _ = sink.add(Some(PanelCommand {
            request_id,
            visible: true,
            panel_id,
            view_id,
            include_icon_bytes,
            anchor_x,
            anchor_y,
            width,
            height,
        }));
    }
}

pub fn push_panel_hide(request_id: u32, panel_id: String, view_id: i64) {
    if let Some(cell) = PANEL_SINK.get()
        && let Ok(guard) = cell.lock()
        && let Some(sink) = guard.as_ref()
    {
        let _ = sink.add(Some(PanelCommand {
            request_id,
            visible: false,
            panel_id,
            view_id,
            include_icon_bytes: false,
            anchor_x: 0.0,
            anchor_y: 0.0,
            width: 0.0,
            height: 0.0,
        }));
    }
}

fn lifecycle_snapshot(presentations: &[(i64, i64)]) -> BarViewLifecycle {
    BarViewLifecycle {
        view_ids: presentations.iter().map(|(view_id, _)| *view_id).collect(),
        generations: presentations
            .iter()
            .map(|(_, generation)| *generation)
            .collect(),
    }
}

pub fn set_bar_view_lifecycle_sink(sink: StreamSink<BarViewLifecycle>) {
    let presentations = BAR_PRESENTATIONS
        .get_or_init(|| Mutex::new(Vec::new()))
        .lock()
        .map(|entries| entries.clone())
        .unwrap_or_default();
    let cell = BAR_VIEW_LIFECYCLE_SINK.get_or_init(|| Mutex::new(None));
    if let Ok(mut guard) = cell.lock() {
        *guard = Some(sink);
        if let Some(sink) = guard.as_ref() {
            let _ = sink.add(lifecycle_snapshot(&presentations));
        }
    }
}

/// Replace the retained bar presentation set and notify subscribers.
pub fn set_bar_presentations(presentations: Vec<(i64, i64)>) {
    let entries = BAR_PRESENTATIONS.get_or_init(|| Mutex::new(Vec::new()));
    if let Ok(mut guard) = entries.lock() {
        *guard = presentations.clone();
    }
    if let Some(cell) = BAR_VIEW_LIFECYCLE_SINK.get()
        && let Ok(guard) = cell.lock()
        && let Some(sink) = guard.as_ref()
    {
        let _ = sink.add(lifecycle_snapshot(&presentations));
    }
}

// ---------------------------------------------------------------------------
// Snapshot streaming
// ---------------------------------------------------------------------------

pub enum Trigger {
    Event,
}

pub fn start_bar_snapshot_stream(sink: StreamSink<BarSnapshot>) {
    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(error) => {
            eprintln!("alice: failed to create tokio runtime: {error}");
            return;
        }
    };

    let _ = TOKIO_HANDLE.set(rt.handle().clone());

    let config = crate::load_native_config();

    // Audio failure must never prevent starting notification delivery.
    let _notification_audio =
        crate::notification_sound::AudioWorker::start(config.notifications.sound.clone())
            .map_err(|error| eprintln!("alice: notification audio startup: {error}"))
            .ok();

    rt.block_on(async {
        let (tx, mut rx) = mpsc::channel::<Trigger>(32);
        let mpris_cache = crate::mpris::MprisCache::new();
        crate::mpris::MprisCache::install_global(mpris_cache.clone());
        let weather_cache = crate::weather::WeatherCache::new();
        // Retain the optional service for the lifetime of the snapshot runtime.
        // Unsupported compositors simply return `None` and preserve startup.
        let _foreign_toplevel_activation =
            crate::foreign_toplevel::ForeignToplevelActivationService::start();
        if let Some(service) = &_foreign_toplevel_activation {
            service.install_global();
        }

        // --- Startup-owned calendar source coordinator ---
        // ICS refreshes and reminder scheduling must not depend on opening the
        // clock panel, so workers are installed before UI requests arrive.
        if let Some(calendar_config) = config.calendar.as_ref() {
            crate::calendar_sources::start_global_coordinator(calendar_config, tx.clone());
        }

        // --- Runtime-owned CalDAV cache and synchronization ---
        if let Some(caldav_config) = config.caldav.as_ref() {
            match caldav_config.validated_for_runtime() {
                Ok(validated) => {
                    if let Err(error) =
                        crate::caldav::service::start_runtime_service(validated, tx.clone())
                    {
                        eprintln!("alice: CalDAV startup error: {error}");
                    }
                }
                Err(error) => eprintln!("alice: CalDAV config error: {error}"),
            }
        }

        // --- 1 s stats timer ---
        let tx_stats = tx.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(tokio::time::Duration::from_secs(1));
            loop {
                interval.tick().await;
                if tx_stats.send(Trigger::Event).await.is_err() {
                    break;
                }
            }
        });

        // --- 30 s clock timer ---
        let tx_clock = tx.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(tokio::time::Duration::from_secs(30));
            loop {
                interval.tick().await;
                if tx_clock.send(Trigger::Event).await.is_err() {
                    break;
                }
            }
        });

        // --- Sway workspace events (blocking subscription in thread pool) ---
        let tx_sway = tx.clone();
        tokio::task::spawn_blocking(move || {
            sway_event_watcher(tx_sway);
        });

        // Unrelated bar refreshes read the cache, never perform network I/O.
        let network_cache = crate::network::CachedNetworkProvider::default();
        tokio::spawn(crate::network::run_network_service(
            network_cache.clone(),
            tx.clone(),
        ));
        // BlueZ work stays in this runtime service; snapshot assembly below
        // only reads its cache.
        let bluetooth_cache = crate::bluetooth::service::BluetoothSnapshotCache::default();
        crate::bluetooth::service::install_command_context(bluetooth_cache.clone(), tx.clone());
        tokio::spawn(crate::bluetooth::service::run_bluetooth_service(
            bluetooth_cache.clone(),
            tx.clone(),
        ));

        // --- SNI watcher (async zbus service) ---
        let tx_sni = tx.clone();
        tokio::spawn(async move {
            if let Err(error) = crate::tray::run_status_notifier_watcher(tx_sni).await {
                eprintln!("alice: SNI watcher error: {error}");
            }
        });

        // Item subscriptions and property reads run independently of snapshot assembly.
        let tx_tray = tx.clone();
        tokio::spawn(async move {
            if let Err(error) = crate::tray::run_tray_runtime(tx_tray).await {
                eprintln!("alice: tray runtime error: {error}");
            }
        });

        // --- Freedesktop notifications server (async zbus service) ---
        let tx_notif = tx.clone();
        let notif_timeout_ms = config.notifications.default_timeout_ms;
        tokio::spawn(async move {
            if let Err(error) =
                crate::notifications::run_notification_server(tx_notif, notif_timeout_ms).await
            {
                eprintln!("alice: notification server error: {error}");
            }
        });

        // --- Weather refresh watcher ---
        match config.weather.validated_for_runtime() {
            Ok(Some(weather_config)) => {
                let tx_weather = tx.clone();
                let cache = weather_cache.clone();
                tokio::spawn(async move {
                    weather_refresh_watcher(weather_config, cache, tx_weather).await;
                });
            }
            Ok(None) => {}
            Err(error) => eprintln!("alice: weather config error: {error}"),
        }

        // --- MPRIS lifecycle/property watcher and position refresh ---
        let tx_mpris = tx.clone();
        let mpris_watcher_cache = mpris_cache.clone();
        tokio::spawn(async move {
            if let Err(error) =
                crate::mpris::run_mpris_runtime_service(mpris_watcher_cache, tx_mpris).await
            {
                eprintln!("alice: MPRIS watcher error: {error:?}");
            }
        });

        let tx_mpris_position = tx.clone();
        let mpris_position_cache = mpris_cache.clone();
        tokio::spawn(async move {
            crate::mpris::media_position_trigger(mpris_position_cache, tx_mpris_position).await;
        });

        // Initial snapshot immediately
        let _ = tx.send(Trigger::Event).await;

        // Main loop with 50 ms debounce
        while rx.recv().await.is_some() {
            tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;
            while rx.try_recv().is_ok() {}

            let snapshot = build_snapshot(
                mpris_cache.clone(),
                weather_cache.clone(),
                config.battery.clone(),
                network_cache.clone(),
                bluetooth_cache.clone(),
            );
            if sink.add(snapshot).is_err() {
                break;
            }
        }
    });
}

async fn weather_refresh_watcher(
    config: crate::config::ValidatedWeatherConfig,
    cache: crate::weather::WeatherCache,
    tx: mpsc::Sender<Trigger>,
) {
    loop {
        match crate::weather::fetch_weather(&config).await {
            Ok(snapshot) => {
                if cache.set(snapshot) {
                    let _ = tx.send(Trigger::Event).await;
                }
            }
            Err(error) => {
                let message =
                    crate::weather::redact_key(&error.log_message(), &config.pirate_weather_key);
                eprintln!("alice: {message}");
            }
        }

        let jitter = weather_jitter_secs();
        tokio::time::sleep(tokio::time::Duration::from_secs(
            config.refresh_interval as u64 + jitter,
        ))
        .await;
    }
}

fn weather_jitter_secs() -> u64 {
    use std::time::{SystemTime, UNIX_EPOCH};

    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs() % 6)
        .unwrap_or(0)
}

fn build_snapshot(
    mpris_cache: Arc<crate::mpris::MprisCache>,
    weather_cache: crate::weather::WeatherCache,
    battery_config: crate::config::BatteryConfig,
    network_cache: crate::network::CachedNetworkProvider,
    bluetooth_cache: crate::bluetooth::service::BluetoothSnapshotCache,
) -> BarSnapshot {
    use crate::battery::SysfsBatteryProvider;
    use crate::clock::LocalClockProvider;
    use crate::mpris::CachedMprisMediaProvider;
    use crate::stats::ProcStatsProvider;
    use crate::sway::SwayWorkspaceProvider;
    use crate::tray::StatusNotifierTrayProvider;

    build_snapshot_from_providers(
        &SwayWorkspaceProvider::new(),
        &CachedMprisMediaProvider::new(mpris_cache),
        &ProcStatsProvider::new(),
        &network_cache,
        &crate::bluetooth::service::CachedBluetoothProvider::new(bluetooth_cache),
        &LocalClockProvider::new(),
        &SysfsBatteryProvider::new(battery_config),
        &crate::weather::CachedWeatherProvider::new(weather_cache),
        &StatusNotifierTrayProvider::new(),
        notification_snapshots(),
        crate::caldav::provider::CalDavCacheProvider::global()
            .map(|provider| provider.snapshot())
            .unwrap_or(crate::caldav::provider::CalDavSnapshot {
                tasks: vec![],
                sync_state: crate::caldav::CalDavSyncState::default(),
            }),
    )
}

fn notification_snapshots() -> Vec<crate::state::NotificationSnapshot> {
    crate::notifications::get_notifications()
}

// This deliberately accepts independent providers so tests can substitute
// each dependency without constructing the production runtime.
#[allow(clippy::too_many_arguments)]
pub(crate) fn build_snapshot_from_providers<W, M, S, N, BP, C, B, WP, T>(
    workspace_provider: &W,
    media_provider: &M,
    stats_provider: &S,
    network_provider: &N,
    bluetooth_provider: &BP,
    clock_provider: &C,
    battery_provider: &B,
    weather_provider: &WP,
    tray_provider: &T,
    notifications: Vec<crate::state::NotificationSnapshot>,
    caldav: crate::caldav::provider::CalDavSnapshot,
) -> BarSnapshot
where
    W: crate::providers::WorkspaceProvider,
    M: crate::providers::MediaProvider,
    S: crate::providers::StatsProvider,
    N: crate::providers::NetworkProvider,
    BP: crate::providers::BluetoothProvider,
    C: crate::providers::ClockProvider,
    B: crate::providers::BatteryProvider,
    WP: crate::providers::WeatherProvider,
    T: crate::providers::TrayProvider,
{
    use crate::state::{ClockSnapshot, NetworkSnapshot};

    let workspaces = workspace_provider.read_workspaces().unwrap_or_default();
    let media = media_provider.read_media().unwrap_or(None);
    let stats = stats_provider
        .read_stats()
        .unwrap_or(crate::providers::Stats {
            memory_usage_percent: 0.0,
            cpu_usage_cores: 0.0,
        });
    let network = network_provider
        .read_network()
        .unwrap_or_else(|error| NetworkSnapshot {
            error: Some(error.message().into()),
            ..NetworkSnapshot::default()
        });
    let bluetooth = bluetooth_provider.read_bluetooth().unwrap_or_default();
    let clock = clock_provider.read_clock().unwrap_or(ClockSnapshot {
        time_zone_code: "UTC".into(),
        date_label: "-- ---".into(),
        time_label: "--:--".into(),
    });
    let battery = battery_provider.read_battery().unwrap_or(None);
    let weather = weather_provider.read_weather().unwrap_or(None);
    let tray_items = tray_provider.read_tray_items().unwrap_or_default();

    BarSnapshot {
        workspaces,
        media,
        memory_usage_percent: stats.memory_usage_percent,
        cpu_usage_cores: stats.cpu_usage_cores,
        bluetooth,
        network,
        clock,
        weather,
        battery,
        tray_items,
        notifications,
        tasks: caldav.tasks,
        caldav_sync_state: caldav.sync_state,
    }
}

fn sway_event_watcher(tx: mpsc::Sender<Trigger>) {
    use swayipc::{Connection, EventType};

    let events = match Connection::new().and_then(|conn| conn.subscribe([EventType::Workspace])) {
        Ok(events) => events,
        Err(error) => {
            eprintln!("alice: sway event subscription failed: {error}");
            return;
        }
    };

    for _event in events {
        if tx.blocking_send(Trigger::Event).is_err() {
            break;
        }
    }
}

#[cfg(test)]
pub fn retained_bar_presentations_for_test() -> Vec<(i64, i64)> {
    BAR_PRESENTATIONS
        .get_or_init(|| Mutex::new(Vec::new()))
        .lock()
        .map(|entries| entries.clone())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::PlatformError;
    use crate::providers::{
        BatteryProvider, BluetoothProvider, ClockProvider, MediaProvider, NetworkProvider, Stats,
        StatsProvider, TrayProvider, WeatherProvider, WorkspaceProvider,
    };
    use crate::state::{
        BatterySnapshot, BluetoothSnapshot, ClockSnapshot, MediaSnapshot, NetworkKind,
        NetworkSnapshot, NotificationSnapshot, NotificationUrgency, TrayItemSnapshot, WeatherPoint,
        WeatherSnapshot, WorkspaceSnapshot,
    };

    struct FakeWorkspaceProvider(Result<Vec<WorkspaceSnapshot>, PlatformError>);
    struct FakeMediaProvider(Result<Option<MediaSnapshot>, PlatformError>);
    struct FakeStatsProvider(Result<Stats, PlatformError>);
    struct FakeNetworkProvider(Result<NetworkSnapshot, PlatformError>);
    struct FakeBluetoothProvider(Result<BluetoothSnapshot, PlatformError>);
    struct FakeClockProvider(Result<ClockSnapshot, PlatformError>);
    struct FakeBatteryProvider(Result<Option<BatterySnapshot>, PlatformError>);
    struct FakeWeatherProvider(Result<Option<WeatherSnapshot>, PlatformError>);
    struct FakeTrayProvider(Result<Vec<TrayItemSnapshot>, PlatformError>);

    impl WorkspaceProvider for FakeWorkspaceProvider {
        fn read_workspaces(&self) -> Result<Vec<WorkspaceSnapshot>, PlatformError> {
            self.0.clone()
        }
    }

    impl MediaProvider for FakeMediaProvider {
        fn read_media(&self) -> Result<Option<MediaSnapshot>, PlatformError> {
            self.0.clone()
        }
    }

    impl StatsProvider for FakeStatsProvider {
        fn read_stats(&self) -> Result<Stats, PlatformError> {
            self.0.clone()
        }
    }

    impl NetworkProvider for FakeNetworkProvider {
        fn read_network(&self) -> Result<NetworkSnapshot, PlatformError> {
            self.0.clone()
        }
    }

    impl BluetoothProvider for FakeBluetoothProvider {
        fn read_bluetooth(&self) -> Result<BluetoothSnapshot, PlatformError> {
            self.0.clone()
        }
    }

    impl ClockProvider for FakeClockProvider {
        fn read_clock(&self) -> Result<ClockSnapshot, PlatformError> {
            self.0.clone()
        }
    }

    impl BatteryProvider for FakeBatteryProvider {
        fn read_battery(&self) -> Result<Option<BatterySnapshot>, PlatformError> {
            self.0.clone()
        }
    }

    impl WeatherProvider for FakeWeatherProvider {
        fn read_weather(&self) -> Result<Option<WeatherSnapshot>, PlatformError> {
            self.0.clone()
        }
    }

    impl TrayProvider for FakeTrayProvider {
        fn read_tray_items(&self) -> Result<Vec<TrayItemSnapshot>, PlatformError> {
            self.0.clone()
        }
    }

    fn err<T>() -> Result<T, PlatformError> {
        Err(PlatformError::new("provider failed"))
    }

    fn media() -> MediaSnapshot {
        MediaSnapshot {
            title: "Song".into(),
            artist: "Artist".into(),
            album_title: "Album".into(),
            art_url: "".into(),
            position_label: "0:01".into(),
            length_label: "0:02".into(),
            position_micros: 1_000_000,
            length_micros: 2_000_000,
            is_playing: true,
        }
    }

    fn weather() -> WeatherSnapshot {
        WeatherSnapshot {
            latitude: 1.0,
            longitude: 2.0,
            timezone: "UTC".into(),
            offset: 0.0,
            units: "us".into(),
            last_updated_unix_secs: 42,
            currently: WeatherPoint {
                time: 42,
                summary: "Clear".into(),
                icon: "clear-day".into(),
                temperature: Some(70.0),
                humidity: Some(0.5),
                precip_probability: Some(0.1),
                wind_speed: Some(5.0),
                wind_bearing: Some(90.0),
            },
            hourly: vec![],
            daily: vec![],
            alerts: vec![],
        }
    }

    #[test]
    fn snapshot_aggregation_uses_fake_provider_values() {
        let notifications = vec![NotificationSnapshot {
            id: 7,
            app_name: "app".into(),
            app_icon: "".into(),
            summary: "summary".into(),
            body: "body".into(),
            urgency: NotificationUrgency::Normal,
            actions: vec![],
            category: None,
            is_read: false,
            received_at_unix_secs: 42,
            image_data: None,
            image_path: None,
        }];

        let snapshot = build_snapshot_from_providers(
            &FakeWorkspaceProvider(Ok(vec![WorkspaceSnapshot {
                label: "1".into(),
                is_focused: true,
                is_visible: true,
            }])),
            &FakeMediaProvider(Ok(Some(media()))),
            &FakeStatsProvider(Ok(Stats {
                memory_usage_percent: 64.0,
                cpu_usage_cores: 1.25,
            })),
            &FakeNetworkProvider(Ok(NetworkSnapshot {
                kind: NetworkKind::Wifi,
                ..NetworkSnapshot::default()
            })),
            &FakeBluetoothProvider(Ok(BluetoothSnapshot {
                available: true,
                ..BluetoothSnapshot::default()
            })),
            &FakeClockProvider(Ok(ClockSnapshot {
                time_zone_code: "UTC".into(),
                date_label: "16 May".into(),
                time_label: "12:34".into(),
            })),
            &FakeBatteryProvider(Ok(Some(BatterySnapshot {
                capacity: 80,
                status: "Charging".into(),
            }))),
            &FakeWeatherProvider(Ok(Some(weather()))),
            &FakeTrayProvider(Ok(vec![TrayItemSnapshot {
                id: "tray".into(),
                label: "Tray".into(),
                service_name: "org.example.Tray".into(),
                object_path: "/StatusNotifierItem".into(),
                icon_png_bytes: None,
                ..TrayItemSnapshot::default()
            }])),
            notifications.clone(),
            crate::caldav::provider::CalDavSnapshot {
                tasks: vec![crate::caldav::NormalizedTask {
                    identity: crate::caldav::TaskResourceIdentity {
                        collection_href: "https://example.test/tasks/".into(),
                        resource_href: "https://example.test/tasks/1.ics".into(),
                    },
                    uid: "one".into(),
                    title: "Task one".into(),
                    collection_name: "Tasks".into(),
                    due_date: Some("2026-07-20".into()),
                    completed_at_unix_secs: None,
                    status: crate::caldav::TaskStatus::Active,
                    priority: crate::caldav::TaskPriority::High,
                }],
                sync_state: crate::caldav::CalDavSyncState {
                    freshness: crate::caldav::CalDavFreshness::Current,
                    last_success_unix_secs: Some(42),
                    error: None,
                    has_cached_data: true,
                },
            },
        );

        assert_eq!(snapshot.workspaces.len(), 1);
        assert_eq!(snapshot.media, Some(media()));
        assert_eq!(snapshot.memory_usage_percent, 64.0);
        assert_eq!(snapshot.cpu_usage_cores, 1.25);
        assert!(snapshot.bluetooth.available);
        assert_eq!(snapshot.network.kind, NetworkKind::Wifi);
        assert_eq!(snapshot.clock.time_label, "12:34");
        assert_eq!(snapshot.weather, Some(weather()));
        assert_eq!(snapshot.tray_items.len(), 1);
        assert_eq!(snapshot.notifications, notifications);
        assert_eq!(snapshot.tasks.len(), 1);
        assert_eq!(snapshot.tasks[0].title, "Task one");
        assert_eq!(
            snapshot.caldav_sync_state.freshness,
            crate::caldav::CalDavFreshness::Current
        );
    }

    #[test]
    fn snapshot_aggregation_falls_back_when_fake_providers_fail() {
        let snapshot = build_snapshot_from_providers(
            &FakeWorkspaceProvider(err()),
            &FakeMediaProvider(err()),
            &FakeStatsProvider(err()),
            &FakeNetworkProvider(err()),
            &FakeBluetoothProvider(err()),
            &FakeClockProvider(err()),
            &FakeBatteryProvider(err()),
            &FakeWeatherProvider(err()),
            &FakeTrayProvider(err()),
            vec![],
            crate::caldav::provider::CalDavSnapshot {
                tasks: vec![],
                sync_state: crate::caldav::CalDavSyncState::default(),
            },
        );

        assert!(snapshot.workspaces.is_empty());
        assert_eq!(snapshot.media, None);
        assert_eq!(snapshot.memory_usage_percent, 0.0);
        assert_eq!(snapshot.cpu_usage_cores, 0.0);
        assert!(!snapshot.bluetooth.available);
        assert_eq!(snapshot.network.kind, NetworkKind::Disconnected);
        assert!(snapshot.network.error.is_some());
        assert_eq!(snapshot.clock.time_zone_code, "UTC");
        assert_eq!(snapshot.clock.date_label, "-- ---");
        assert_eq!(snapshot.clock.time_label, "--:--");
        assert_eq!(snapshot.battery, None);
        assert_eq!(snapshot.weather, None);
        assert!(snapshot.tray_items.is_empty());
        assert!(snapshot.notifications.is_empty());
    }

    #[test]
    fn lifecycle_snapshot_keeps_view_ids_and_generations_aligned() {
        let snapshot = lifecycle_snapshot(&[(3, 7), (9, 11)]);
        assert_eq!(snapshot.view_ids, vec![3, 9]);
        assert_eq!(snapshot.generations, vec![7, 11]);
    }

    #[test]
    fn empty_presentation_set_publishes_empty_snapshot() {
        let snapshot = lifecycle_snapshot(&[]);
        assert!(snapshot.view_ids.is_empty());
        assert!(snapshot.generations.is_empty());
    }
}
