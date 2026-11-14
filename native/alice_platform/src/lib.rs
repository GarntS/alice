//! Native platform library for Alice.
//!
//! This crate is consumed in two ways:
//!
//! 1. Via `flutter_rust_bridge` — the generated bridge code in
//!    `frb_generated.rs` calls the public functions in `api.rs` from Dart.
//!    Run `flutter_rust_bridge_codegen generate` to (re)produce that file.
//!
//! 2. Via two thin `extern "C"` functions used by the C++ panel-process socket
//!    listener to forward show/hide events into the Dart `StreamSink`.

pub mod api;
pub mod battery;
pub mod bluetooth;
pub mod caldav;
pub mod calendar;
pub(crate) mod calendar_sources;
pub mod clock;
pub mod config;
pub mod mpris;
pub mod network;
pub(crate) mod notification_sound;
pub mod notifications;
pub mod providers;
pub mod runtime;
pub mod state;
pub mod stats;
pub mod sway;
pub mod tray;
pub mod tray_menu;
pub mod tray_menu_service;
pub mod weather;

// frb_generated.rs is produced by `flutter_rust_bridge_codegen generate`.
mod foreign_toplevel;
mod frb_generated;

use std::ffi::CStr;
use std::os::raw::c_char;

use config::AliceConfig;

// ---------------------------------------------------------------------------
// Shared error type (imported as `crate::PlatformError` throughout modules)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlatformError {
    message: String,
}

impl PlatformError {
    pub fn new(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
        }
    }

    pub fn message(&self) -> &str {
        &self.message
    }
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

pub(crate) fn load_native_config() -> AliceConfig {
    config::default_config_path()
        .and_then(|path| AliceConfig::load_or_create_default(&path))
        .unwrap_or_default()
}

// ---------------------------------------------------------------------------
// C FFI — panel command bridge
//
// Called from the showPanel/hidePanel MethodChannel handler in
// alice_application.cc after the C++ code has created/updated the panel GTK
// window. These functions forward the command into the Dart-side
// `StreamSink<Option<PanelCommand>>` registered by `watch_panel_commands`.
// ---------------------------------------------------------------------------

/// Notify the Dart panel that it should show the given panel type.
///
/// # Safety
/// `panel_id` must be a valid, null-terminated C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn alice_notify_panel_show(
    request_id: u32,
    panel_id: *const c_char,
    view_id: i64,
    include_icon_bytes: bool,
    anchor_x: f64,
    anchor_y: f64,
    width: f64,
    height: f64,
) {
    if panel_id.is_null() {
        return;
    }
    let id = match unsafe { CStr::from_ptr(panel_id) }.to_str() {
        Ok(s) => s.to_string(),
        Err(_) => return,
    };
    runtime::push_panel_show(
        request_id,
        id,
        view_id,
        include_icon_bytes,
        anchor_x,
        anchor_y,
        width,
        height,
    );
}

/// Notify Dart of a request-scoped panel dismissal.
///
/// # Safety
/// `panel_id` must be a valid, null-terminated C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn alice_notify_panel_hide(
    request_id: u32,
    panel_id: *const c_char,
    view_id: i64,
) {
    if panel_id.is_null() {
        return;
    }
    if let Ok(id) = unsafe { CStr::from_ptr(panel_id) }.to_str() {
        runtime::push_panel_hide(request_id, id.to_owned(), view_id);
    }
}

/// Replace the retained native bar presentation set. Called after any topology
/// change with the current `(view_id, generation)` identity pairs.
///
/// # Safety
/// When `count` is nonzero, `view_ids` and `generations` must each point to
/// `count` initialized `i64` values that remain valid for the duration of this
/// call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn alice_set_bar_presentations(
    view_ids: *const i64,
    generations: *const i64,
    count: usize,
) {
    if count != 0 && (view_ids.is_null() || generations.is_null()) {
        return;
    }
    let mut presentations = Vec::with_capacity(count);
    if count != 0 {
        let ids = unsafe { std::slice::from_raw_parts(view_ids, count) };
        let gens = unsafe { std::slice::from_raw_parts(generations, count) };
        for i in 0..count {
            // Generation 0 means "no presentation"; never publish it.
            if gens[i] > 0 {
                presentations.push((ids[i], gens[i]));
            }
        }
    }
    runtime::set_bar_presentations(presentations);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use crate::config::AliceConfig;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn bar_presentations_ffi_drops_non_positive_generations() {
        let view_ids = [5i64, 6, 7];
        let generations = [10i64, 0, 12];
        unsafe {
            super::alice_set_bar_presentations(
                view_ids.as_ptr(),
                generations.as_ptr(),
                view_ids.len(),
            );
        }
        assert_eq!(
            crate::runtime::retained_bar_presentations_for_test(),
            vec![(5, 10), (7, 12)]
        );

        // An empty set clears the retained snapshot (zero-output state).
        unsafe { super::alice_set_bar_presentations(std::ptr::null(), std::ptr::null(), 0) };
        assert!(crate::runtime::retained_bar_presentations_for_test().is_empty());
    }

    #[test]
    fn config_load_test_uses_explicit_temp_path() {
        let unique = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .expect("clock should be monotonic enough for test")
            .as_nanos();
        let root = std::env::temp_dir().join(format!("alice-lib-config-test-{unique}"));
        let path = root.join("alice/config.yaml");

        let config = AliceConfig::load_or_create_default(&path)
            .expect("config should load from explicit temp path");
        assert_eq!(config.accent_color, "#4C956C");
        assert!(path.exists());

        std::fs::remove_dir_all(root).expect("temp config tree should be removable");
    }
}
