#include "alice_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <gtk-layer-shell.h>

#include <cstring>
#include <vector>

#include "alice_layer_shell_bridge.h"
#include "alice_platform_bridge.h"
#include "alice_topology.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr char kPlatformChannelName[] = "alice/platform";

// The pinned Linux embedder can only start a graphical engine through the
// implicit FlView created by fl_view_new(), and it rejects removal of that view
// (see design.md "Feasibility Gate Result"). The implicit view is therefore the
// session anchor: it is created once, hosted by an immortal window, hidden when
// no output exists, and retargeted to another monitor with a fresh generation
// when one returns. Every other presentation is disposable.

GdkMonitor* primary_or_first_monitor(GdkDisplay* display) {
  if (display == nullptr) return nullptr;
  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  if (primary != nullptr) return primary;
  return gdk_display_get_n_monitors(display) > 0
      ? gdk_display_get_monitor(display, 0)
      : nullptr;
}

gint monitor_width(GdkMonitor* monitor) {
  if (monitor == nullptr) return 1280;
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  return geometry.width;
}

void configure_layer_shell_bar_window(GtkWindow* window, GdkMonitor* monitor) {
  AliceSurfacePlacementFFI bar_placement = alice_layer_shell_bar_placement();
  gint width = monitor_width(monitor);

  gtk_layer_init_for_window(window);
  gtk_layer_set_namespace(window, "alice-bar");
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_TOP);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, FALSE);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_LEFT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_TOP, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_BOTTOM, 0);
  gtk_layer_auto_exclusive_zone_enable(window);
  gtk_layer_set_respect_close(window, TRUE);

  if (monitor != nullptr) {
    gtk_layer_set_monitor(window, monitor);
  }

  gtk_widget_set_size_request(GTK_WIDGET(window), width,
                              static_cast<gint>(bar_placement.height));
  gtk_window_set_default_size(window, width,
                              static_cast<gint>(bar_placement.height));
  gtk_window_resize(window, width, static_cast<gint>(bar_placement.height));
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
}

void configure_bar_fallback_window(GtkWindow* window, GdkMonitor* monitor) {
  AliceSurfacePlacementFFI bar_placement = alice_layer_shell_bar_placement();
  gint width = monitor_width(monitor);
  gint height = static_cast<gint>(bar_placement.height);

  gtk_window_set_default_size(window, width, height);
  gtk_window_resize(window, width, height);
  gtk_widget_set_size_request(GTK_WIDGET(window), width, height);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_stick(window);
  gtk_window_set_keep_above(window, TRUE);
}

void configure_layer_shell_panel_window(GtkWindow* window,
                                        GdkMonitor* monitor) {
  AliceSurfacePlacementFFI placement = alice_layer_shell_panel_placement();

  gtk_layer_init_for_window(window);
  gtk_layer_set_namespace(window, "alice-panel");
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_OVERLAY);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, FALSE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, FALSE);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_TOP, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_LEFT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_BOTTOM, 0);
  gtk_layer_set_exclusive_zone(window, 0);
  // Panels are app-controlled transients. Keeping the surface under app control
  // makes dismissal ordering deterministic (identity invalidation, transient
  // dismissal, then native destruction) when an output is removed.
  gtk_layer_set_respect_close(window, FALSE);
  if (monitor != nullptr) {
    gtk_layer_set_monitor(window, monitor);
  }

  gtk_widget_set_size_request(GTK_WIDGET(window),
                              static_cast<gint>(placement.width),
                              static_cast<gint>(placement.height));
  gtk_window_set_default_size(window, static_cast<gint>(placement.width),
                              static_cast<gint>(placement.height));
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
}

void configure_layer_shell_dismiss_window(GtkWindow* window,
                                          GdkMonitor* monitor) {
  gtk_layer_init_for_window(window);
  gtk_layer_set_namespace(window, "alice-panel-dismiss");
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_TOP);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_TOP, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_LEFT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_BOTTOM, 0);
  gtk_layer_set_exclusive_zone(window, 0);
  // App-owned overlay: the compositor must not destroy it on output removal.
  // The session hides it explicitly; a destroyed window would dangle.
  gtk_layer_set_respect_close(window, FALSE);
  if (monitor != nullptr) {
    gtk_layer_set_monitor(window, monitor);
  }

  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
}

void configure_layer_shell_notification_popup_window(GtkWindow* window,
                                                     GdkMonitor* monitor) {
  AliceSurfacePlacementFFI placement =
      alice_layer_shell_notification_popup_placement();

  gtk_layer_init_for_window(window);
  gtk_layer_set_namespace(window, "alice-notification-popups");
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_OVERLAY);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, FALSE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, FALSE);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_TOP, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_LEFT, 0);
  gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_BOTTOM, 0);
  gtk_layer_set_exclusive_zone(window, 0);
  // Session-owned overlay: hide explicitly instead of being destroyed by the
  // compositor when its output disappears.
  gtk_layer_set_respect_close(window, FALSE);
  if (monitor != nullptr) {
    gtk_layer_set_monitor(window, monitor);
  }

  gint initial_height = static_cast<gint>(placement.height);
  if (initial_height <= 0 && monitor != nullptr) {
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    initial_height = geometry.height;
  }
  if (initial_height <= 0) {
    initial_height = 720;
  }

  gtk_widget_set_size_request(GTK_WIDGET(window),
                              static_cast<gint>(placement.width),
                              initial_height);
  gtk_window_set_default_size(window, static_cast<gint>(placement.width),
                              initial_height);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
}

void configure_panel_fallback_window(GtkWindow* window) {
  AliceSurfacePlacementFFI placement = alice_layer_shell_panel_placement();
  gtk_window_set_default_size(window, static_cast<gint>(placement.width),
                              static_cast<gint>(placement.height));
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
}

void configure_notification_popup_fallback_window(GtkWindow* window) {
  AliceSurfacePlacementFFI placement =
      alice_layer_shell_notification_popup_placement();
  gint initial_height = static_cast<gint>(placement.height);
  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* monitor = primary_or_first_monitor(display);
  if (initial_height <= 0 && monitor != nullptr) {
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    initial_height = geometry.height;
  }
  if (initial_height <= 0) {
    initial_height = 720;
  }
  gtk_window_set_default_size(window, static_cast<gint>(placement.width),
                              initial_height);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
}

void make_window_transparent(GtkWindow* window) {
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  GdkScreen* screen = gtk_window_get_screen(window);
  if (screen != nullptr) {
    GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(GTK_WIDGET(window), visual);
    }
  }
}

void flush_display() {
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) gdk_display_flush(display);
}

}  // namespace

// ---------------------------------------------------------------------------
// Records
// ---------------------------------------------------------------------------

typedef struct _AliceApplication AliceApplication;
typedef struct _AliceBar AliceBar;
typedef struct _AlicePanel AlicePanel;

struct _AliceBar {
  GtkWindow* window;      // owned by the record (not for the implicit host)
  FlView* fl_view;        // child of `window`, borrowed
  GdkMonitor* monitor;    // strong reference while the record exists
  int64_t view_id;
  uint64_t generation;
  gboolean implicit;      // immortal host window; hide instead of destroy
  gboolean closed;        // compositor requested close; retire on reconcile
  gulong delete_handler_id;
  _AliceApplication* app;
};

struct _AlicePanel {
  GtkApplicationWindow* gtk_window;
  FlView*               fl_view;
  int64_t               view_id;
  gchar*                panel_id;
  uint32_t              request_id;
  // Geometry stored on each showPanel call
  gdouble               anchor_x;
  gdouble               anchor_y;
  gdouble               width;
  gdouble               height;
  gint                  output_x;
  gint                  output_y;
  gchar*                alignment;
  gboolean              include_icon_bytes;
  gint                  panel_top_gap_px;
  GdkMonitor*           monitor;  // strong truth for placement
  // Source identity; cleared before the source record is released.
  AliceBar*             source_bar;
  int64_t               source_view_id;
  uint64_t              source_generation;
  // Back-references
  _AliceApplication*    app;
};

struct _AliceNotificationPopup {
  GtkApplicationWindow* gtk_window;
  FlView*               fl_view;
  int64_t               view_id;
  gint                  panel_top_gap_px;
  GdkMonitor*           monitor;  // strong reference while created
  _AliceApplication*    app;
};

typedef struct _AliceNotificationPopup AliceNotificationPopup;

struct _AliceApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;

  // Session (application scope)
  FlEngine* engine;              // borrowed from implicit_view
  FlView*   implicit_view;       // immortal session anchor
  GtkWindow* implicit_window;    // immortal host; hidden when unassigned
  gboolean  engine_started;
  gboolean  session_hold;
  gboolean  fallback_mode;
  gboolean  layer_shell_supported;
  gboolean  shutting_down;

  FlMethodChannel* platform_channel;

  GPtrArray*  bars;              // active AliceBar* only
  GHashTable* bars_by_view_id;   // int64_t* → AliceBar*
  AliceBar*   implicit_bar;      // active record for the immortal host, or null
  uint64_t    next_generation;

  GHashTable* panels;            // gchar* panel_id → AlicePanel*
  AliceNotificationPopup* notification_popup;
  GtkWindow* dismiss_window;
  gchar* current_panel_id;
  uint32_t latest_panel_request_id;

  guint reconcile_source_id;
  guint reconcile_retry_source_id;
  guint reconcile_retry_count;
  gulong monitor_added_handler;
  gulong monitor_removed_handler;
};

G_DEFINE_TYPE(AliceApplication, alice_application, GTK_TYPE_APPLICATION)

// ---------------------------------------------------------------------------
// Forward declarations
// ---------------------------------------------------------------------------

static void update_panel_window_geometry(AliceApplication* self,
                                         AlicePanel* panel);
static void update_notification_popup_geometry(AliceApplication* self,
                                               AliceNotificationPopup* popup);
static void schedule_reconcile(AliceApplication* self);
static void retire_bar(AliceApplication* self, AliceBar* bar);
static void publish_bar_presentations(AliceApplication* self);
static void shutdown_session(AliceApplication* self);
static gboolean dismiss_window_button_press_event(GtkWidget* widget,
                                                  GdkEventButton* event,
                                                  gpointer user_data);

// ---------------------------------------------------------------------------
// Record cleanup
// ---------------------------------------------------------------------------

static void alice_panel_free(gpointer data) {
  AlicePanel* panel = static_cast<AlicePanel*>(data);
  g_clear_object(&panel->monitor);
  g_free(panel->panel_id);
  g_free(panel->alignment);
  g_free(panel);
}

static void alice_notification_popup_free(AliceNotificationPopup* popup) {
  if (popup == nullptr) return;
  g_clear_object(&popup->monitor);
  g_free(popup);
}

static AliceBar* find_bar_by_identity(AliceApplication* self,
                                      int64_t view_id,
                                      uint64_t generation) {
  if (generation == 0) return nullptr;
  auto* bar = static_cast<AliceBar*>(
      g_hash_table_lookup(self->bars_by_view_id, &view_id));
  if (bar == nullptr) return nullptr;
  if (bar->generation != generation) return nullptr;
  return bar;
}

static AlicePanel* find_panel_by_view_id(AliceApplication* self,
                                         int64_t view_id) {
  GHashTableIter iter;
  gpointer key, value;
  g_hash_table_iter_init(&iter, self->panels);
  while (g_hash_table_iter_next(&iter, &key, &value)) {
    auto* panel = static_cast<AlicePanel*>(value);
    if (panel->view_id == view_id) return panel;
  }
  return nullptr;
}

static void publish_bar_presentations(AliceApplication* self) {
  std::vector<int64_t> view_ids;
  std::vector<int64_t> generations;
  for (guint i = 0; i < self->bars->len; ++i) {
    auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, i));
    view_ids.push_back(bar->view_id);
    generations.push_back(static_cast<int64_t>(bar->generation));
  }
  alice_set_bar_presentations(view_ids.data(), generations.data(),
                              view_ids.size());
}

// ---------------------------------------------------------------------------
// Session lifetime
// ---------------------------------------------------------------------------

static void setup_platform_channels(AliceApplication* self);

// Creates the implicit view (and therefore the engine object) together with its
// immortal host window. The engine is not started until the view is realized by
// the first bind, which is what lets a zero-output startup hold the session
// without a running engine.
static void ensure_session_created(AliceApplication* self) {
  if (self->implicit_view != nullptr) return;

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  if (self->dart_entrypoint_arguments != nullptr) {
    fl_dart_project_set_dart_entrypoint_arguments(project,
                                                  self->dart_entrypoint_arguments);
  }

  FlView* view = fl_view_new(project);
  self->implicit_view = view;
  self->engine = fl_view_get_engine(view);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->implicit_window = window;
  make_window_transparent(window);
  gtk_window_set_title(window, "alice");

  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    configure_layer_shell_bar_window(window, nullptr);
  }

  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &transparent);
  gtk_widget_set_hexpand(GTK_WIDGET(view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(view), TRUE);
  AliceSurfacePlacementFFI placement = alice_layer_shell_bar_placement();
  gtk_widget_set_size_request(GTK_WIDGET(view), monitor_width(nullptr),
                              static_cast<gint>(placement.height));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  setup_platform_channels(self);

  g_message("Alice session created (engine=%p layer_shell=%d)",
            static_cast<void*>(self->engine), self->layer_shell_supported);
}

static void ensure_engine_started(AliceApplication* self) {
  if (self->engine_started) return;
  // Realizing the implicit view starts the engine.
  gtk_widget_realize(GTK_WIDGET(self->implicit_view));
  self->engine_started = TRUE;
  g_message("Alice engine started (implicit view id=%lld)",
            static_cast<long long>(fl_view_get_id(self->implicit_view)));
}

static void begin_session(AliceApplication* self) {
  if (self->session_hold) return;
  // GtkApplication drops its own hold when the last window closes; the session
  // must survive that.
  g_application_hold(G_APPLICATION(self));
  self->session_hold = TRUE;
  g_message("Alice session hold acquired");
}

static void release_session_hold(AliceApplication* self) {
  if (!self->session_hold) return;
  self->session_hold = FALSE;
  g_application_release(G_APPLICATION(self));
  g_message("Alice session hold released");
}

// ---------------------------------------------------------------------------
// Bar presentations
// ---------------------------------------------------------------------------

static gboolean bar_delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                     gpointer user_data) {
  auto* bar = static_cast<AliceBar*>(user_data);
  AliceApplication* self = bar->app;
  // The compositor closed the surface (or the user asked to close the window).
  // Never destroy here: the record is retired and reconciled, and the implicit
  // host is re-shown, so a close on an active output produces a fresh bar.
  if (!bar->closed) {
    bar->closed = TRUE;
    g_message("Alice bar close requested (view=%lld generation=%llu implicit=%d)",
              static_cast<long long>(bar->view_id),
              static_cast<unsigned long long>(bar->generation),
              bar->implicit);
    schedule_reconcile(self);
  }
  return TRUE;
}

// Flutter's implicit view connects GtkWidget::delete-event to
// System.requestAppExit, whose default Dart response quits the application.
// For a bar session a compositor close is a topology event, not an exit, so
// remove the embedder's handler and use bar_delete_event_cb instead. This is
// what makes an output-removal close survivable.
static void detach_flutter_close_handler(GtkWidget* window) {
  const guint signal_id = g_signal_lookup("delete-event", GTK_TYPE_WIDGET);
  if (signal_id == 0) return;
  g_signal_handlers_disconnect_matched(window, G_SIGNAL_MATCH_ID, signal_id, 0,
                                       nullptr, nullptr, nullptr);
}

static void register_bar(AliceApplication* self, AliceBar* bar) {
  g_ptr_array_add(self->bars, bar);
  g_hash_table_insert(self->bars_by_view_id, &bar->view_id, bar);
}

static AliceBar* create_secondary_bar(AliceApplication* self,
                                      GdkMonitor* monitor,
                                      uint64_t generation) {
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  make_window_transparent(window);
  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    configure_layer_shell_bar_window(window, monitor);
  } else {
    configure_bar_fallback_window(window, monitor);
  }
  gtk_window_set_title(window, "alice");

  FlView* view = fl_view_new_for_engine(self->engine);
  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &transparent);
  gtk_widget_set_hexpand(GTK_WIDGET(view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(view), TRUE);
  AliceSurfacePlacementFFI placement = alice_layer_shell_bar_placement();
  gtk_widget_set_size_request(GTK_WIDGET(view), monitor_width(monitor),
                              static_cast<gint>(placement.height));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  auto* bar = g_new0(AliceBar, 1);
  bar->window = window;
  bar->fl_view = view;
  bar->monitor = monitor == nullptr ? nullptr : GDK_MONITOR(g_object_ref(monitor));
  bar->view_id = fl_view_get_id(view);
  bar->generation = generation;
  bar->implicit = FALSE;
  bar->app = self;

  register_bar(self, bar);
  bar->delete_handler_id = g_signal_connect(
      window, "delete-event", G_CALLBACK(bar_delete_event_cb), bar);

  gtk_widget_show_all(GTK_WIDGET(window));
  flush_display();
  g_message("Alice secondary bar created (view=%lld generation=%llu monitor=%p)",
            static_cast<long long>(bar->view_id),
            static_cast<unsigned long long>(bar->generation),
            static_cast<void*>(monitor));
  return bar;
}

// Shows/retargets the immortal implicit-view host as the bar for `monitor`.
static AliceBar* bind_implicit_bar(AliceApplication* self, GdkMonitor* monitor,
                                   uint64_t generation) {
  ensure_session_created(self);
  if (self->implicit_view == nullptr || self->implicit_window == nullptr) {
    return nullptr;
  }

  if (self->implicit_bar != nullptr) {
    // A stale record still points at the host (normally retired by the plan).
    retire_bar(self, self->implicit_bar);
  }

  GtkWindow* window = self->implicit_window;
  AliceSurfacePlacementFFI placement = alice_layer_shell_bar_placement();
  const gint width = monitor_width(monitor);
  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    if (monitor != nullptr) {
      gtk_layer_set_monitor(window, monitor);
    }
  } else if (monitor != nullptr) {
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    gtk_window_move(window, geometry.x, geometry.y);
  }

  gtk_widget_set_size_request(GTK_WIDGET(window), width,
                              static_cast<gint>(placement.height));
  gtk_window_resize(window, width, static_cast<gint>(placement.height));
  gtk_widget_set_size_request(GTK_WIDGET(self->implicit_view), width,
                              static_cast<gint>(placement.height));

  gtk_widget_show_all(GTK_WIDGET(window));
  ensure_engine_started(self);
  detach_flutter_close_handler(GTK_WIDGET(window));
  gtk_widget_grab_focus(GTK_WIDGET(self->implicit_view));

  // Reassert geometry after mapping: layer-shell size requests issued before
  // the surface is created are not always applied to the new output.
  gtk_window_resize(window, width, static_cast<gint>(placement.height));
  flush_display();

  auto* bar = g_new0(AliceBar, 1);
  bar->window = window;
  bar->fl_view = self->implicit_view;
  bar->monitor = monitor == nullptr ? nullptr : GDK_MONITOR(g_object_ref(monitor));
  bar->view_id = fl_view_get_id(self->implicit_view);
  bar->generation = generation;
  bar->implicit = TRUE;
  bar->app = self;

  self->implicit_bar = bar;
  register_bar(self, bar);
  bar->delete_handler_id = g_signal_connect(
      window, "delete-event", G_CALLBACK(bar_delete_event_cb), bar);

  g_message("Alice implicit bar bound (view=%lld generation=%llu monitor=%p)",
            static_cast<long long>(bar->view_id),
            static_cast<unsigned long long>(bar->generation),
            static_cast<void*>(monitor));
  return bar;
}

// Retires a presentation: invalidate identity and dependent transients first,
// then release native resources. The implicit host is hidden, never destroyed.
static void retire_bar(AliceApplication* self, AliceBar* bar) {
  if (bar == nullptr) return;

  if (g_hash_table_lookup(self->bars_by_view_id, &bar->view_id) == bar) {
    g_hash_table_remove(self->bars_by_view_id, &bar->view_id);
  }
  g_ptr_array_remove(self->bars, bar);

  // Transients must be dismissed while the record is still identifiable.
  GHashTableIter iter;
  gpointer key, value;
  g_hash_table_iter_init(&iter, self->panels);
  while (g_hash_table_iter_next(&iter, &key, &value)) {
    auto* panel = static_cast<AlicePanel*>(value);
    if (panel->source_bar != bar) continue;
    g_message("Alice panel '%s' belongs to retired presentation "
              "(view=%lld generation=%llu visible=%d)",
              panel->panel_id, static_cast<long long>(bar->view_id),
              static_cast<unsigned long long>(bar->generation),
              gtk_widget_get_visible(GTK_WIDGET(panel->gtk_window)));
    if (gtk_widget_get_visible(GTK_WIDGET(panel->gtk_window))) {
      g_message("Alice dismissing panel '%s' for retired presentation "
                "(view=%lld generation=%llu)",
                panel->panel_id, static_cast<long long>(bar->view_id),
                static_cast<unsigned long long>(bar->generation));
      gtk_widget_hide(GTK_WIDGET(panel->gtk_window));
      alice_notify_panel_hide(panel->request_id, panel->panel_id,
                              panel->view_id);
    }
    panel->source_bar = nullptr;
    panel->source_view_id = 0;
    panel->source_generation = 0;
    if (self->current_panel_id != nullptr &&
        g_strcmp0(self->current_panel_id, panel->panel_id) == 0) {
      g_clear_pointer(&self->current_panel_id, g_free);
    }
  }
  if (self->current_panel_id == nullptr && self->dismiss_window != nullptr) {
    gtk_widget_hide(GTK_WIDGET(self->dismiss_window));
  }
  if (self->notification_popup != nullptr && bar->monitor != nullptr &&
      self->notification_popup->monitor == bar->monitor) {
    gtk_widget_hide(GTK_WIDGET(self->notification_popup->gtk_window));
  }

  if (bar->delete_handler_id != 0) {
    g_signal_handler_disconnect(bar->window, bar->delete_handler_id);
    bar->delete_handler_id = 0;
  }

  if (bar->implicit) {
    gtk_widget_hide(GTK_WIDGET(bar->window));
    self->implicit_bar = nullptr;
  } else {
    // Disposes the FlView, which requests asynchronous RemoveView from the
    // engine. The view ID is never reused.
    gtk_widget_destroy(GTK_WIDGET(bar->window));
  }

  g_clear_object(&bar->monitor);
  g_free(bar);
}

// ---------------------------------------------------------------------------
// Topology reconciliation
// ---------------------------------------------------------------------------

// GDK3 removes disabled outputs from the list asynchronously and may report a
// newly enabled output with zero geometry until the compositor configures it.
// Treat zero-sized monitors as not yet active and retry reconciliation briefly.
static bool monitor_has_usable_geometry(GdkMonitor* monitor) {
  if (monitor == nullptr) return false;
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  return geometry.width > 0 && geometry.height > 0;
}

static bool display_has_unusable_monitor() {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return false;
  const gint count = gdk_display_get_n_monitors(display);
  for (gint i = 0; i < count; ++i) {
    if (!monitor_has_usable_geometry(gdk_display_get_monitor(display, i))) {
      return true;
    }
  }
  return false;
}

static std::vector<AliceMonitorToken> active_monitor_tokens() {
  std::vector<AliceMonitorToken> tokens;
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return tokens;

  const gint count = gdk_display_get_n_monitors(display);
  std::vector<GdkMonitor*> monitors;
  for (gint i = 0; i < count; ++i) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    if (!monitor_has_usable_geometry(monitor)) continue;
    bool duplicate = false;
    for (GdkMonitor* existing : monitors) {
      if (existing == monitor) duplicate = true;
    }
    if (!duplicate) monitors.push_back(monitor);
  }

  // Primary first, then GDK enumeration order: deterministic assignment.
  for (GdkMonitor* monitor : monitors) {
    if (gdk_monitor_is_primary(monitor)) {
      tokens.push_back(reinterpret_cast<AliceMonitorToken>(monitor));
    }
  }
  for (GdkMonitor* monitor : monitors) {
    if (!gdk_monitor_is_primary(monitor)) {
      tokens.push_back(reinterpret_cast<AliceMonitorToken>(monitor));
    }
  }
  return tokens;
}

static GdkMonitor* monitor_for_token(AliceMonitorToken token) {
  GdkMonitor* monitor = reinterpret_cast<GdkMonitor*>(token);
  return monitor;
}

static gboolean reconcile_cb(gpointer user_data);

static gboolean reconcile_retry_cb(gpointer user_data) {
  auto* self = ALICE_APPLICATION(user_data);
  self->reconcile_retry_source_id = 0;
  return reconcile_cb(self);
}

static gboolean reconcile_cb(gpointer user_data) {
  auto* self = ALICE_APPLICATION(user_data);
  self->reconcile_source_id = 0;
  if (self->shutting_down) return G_SOURCE_REMOVE;

  const std::vector<AliceMonitorToken> tokens = active_monitor_tokens();

  AliceTopologyState state = {};
  if (self->implicit_bar != nullptr) {
    state.implicit.valid = true;
    state.implicit.kind = ALICE_PRESENTATION_IMPLICIT;
    state.implicit.monitor = reinterpret_cast<AliceMonitorToken>(
        self->implicit_bar->monitor);
    state.implicit.generation = self->implicit_bar->generation;
    state.implicit.closed = self->implicit_bar->closed;
  }
  for (guint i = 0; i < self->bars->len; ++i) {
    auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, i));
    if (bar->implicit) continue;
    if (state.secondary_count >= ALICE_TOPOLOGY_MAX_MONITORS) break;
    AlicePresentation* secondary =
        &state.secondaries[state.secondary_count++];
    secondary->valid = true;
    secondary->kind = ALICE_PRESENTATION_SECONDARY;
    secondary->monitor =
        reinterpret_cast<AliceMonitorToken>(bar->monitor);
    secondary->generation = bar->generation;
    secondary->closed = bar->closed;
  }

  const AliceTopologyPlan plan = alice_topology_plan(
      &state, tokens.data(), tokens.size(), self->next_generation);
  self->next_generation = plan.next_generation;

  for (size_t i = 0; i < plan.action_count; ++i) {
    const AliceTopologyAction* action = &plan.actions[i];
    switch (action->type) {
      case ALICE_TOPOLOGY_HIDE_IMPLICIT:
        if (self->implicit_bar != nullptr) {
          retire_bar(self, self->implicit_bar);
        }
        break;
      case ALICE_TOPOLOGY_BIND_IMPLICIT:
        ensure_session_created(self);
        bind_implicit_bar(self, monitor_for_token(action->monitor),
                          action->generation);
        break;
      case ALICE_TOPOLOGY_CREATE_SECONDARY:
        ensure_session_created(self);
        create_secondary_bar(self, monitor_for_token(action->monitor),
                             action->generation);
        break;
      case ALICE_TOPOLOGY_RETIRE_SECONDARY: {
        AliceBar* target = nullptr;
        for (guint j = 0; j < self->bars->len; ++j) {
          auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, j));
          if (bar->implicit) continue;
          if (reinterpret_cast<AliceMonitorToken>(bar->monitor) !=
              action->monitor) {
            continue;
          }
          if (action->generation != 0 &&
              bar->generation != action->generation) {
            continue;
          }
          target = bar;
          if (action->generation != 0) break;
        }
        if (target != nullptr) retire_bar(self, target);
        break;
      }
    }
  }

  publish_bar_presentations(self);

  if (display_has_unusable_monitor() && self->reconcile_retry_count < 40) {
    self->reconcile_retry_count++;
    if (self->reconcile_retry_source_id == 0) {
      self->reconcile_retry_source_id =
          g_timeout_add(250, reconcile_retry_cb, self);
    }
  } else {
    self->reconcile_retry_count = 0;
  }
  return G_SOURCE_REMOVE;
}

static void schedule_reconcile(AliceApplication* self) {
  if (self->shutting_down) return;
  if (self->reconcile_source_id != 0) return;
  self->reconcile_source_id = g_idle_add(reconcile_cb, self);
}

static void monitor_added_cb(GdkDisplay* display, GdkMonitor* monitor,
                             gpointer user_data) {
  auto* self = ALICE_APPLICATION(user_data);
  g_message("Alice monitor added: %p", static_cast<void*>(monitor));
  schedule_reconcile(self);
}

static void monitor_removed_cb(GdkDisplay* display, GdkMonitor* monitor,
                               gpointer user_data) {
  auto* self = ALICE_APPLICATION(user_data);
  g_message("Alice monitor removed: %p", static_cast<void*>(monitor));
  // Mark affected records closed so they are retired even if the display has
  // already stopped reporting the monitor by the time we reconcile.
  for (guint i = 0; i < self->bars->len; ++i) {
    auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, i));
    if (bar->monitor == monitor) bar->closed = TRUE;
  }
  schedule_reconcile(self);
}

// ---------------------------------------------------------------------------
// Transients: dismiss overlay
// ---------------------------------------------------------------------------

static void create_dismiss_window(AliceApplication* self) {
  if (self->dismiss_window != nullptr) return;
  self->dismiss_window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  make_window_transparent(self->dismiss_window);
  gtk_window_set_title(self->dismiss_window, "alice-panel-dismiss");
  g_signal_connect(self->dismiss_window, "button-press-event",
                   G_CALLBACK(dismiss_window_button_press_event), self);
  gtk_widget_add_events(GTK_WIDGET(self->dismiss_window),
                        GDK_BUTTON_PRESS_MASK);
  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    configure_layer_shell_dismiss_window(self->dismiss_window, nullptr);
  }
  GtkWidget* dismiss_box = gtk_event_box_new();
  gtk_widget_set_app_paintable(dismiss_box, TRUE);
  gtk_container_add(GTK_CONTAINER(self->dismiss_window), dismiss_box);
  gtk_widget_show(dismiss_box);
  gtk_widget_hide(GTK_WIDGET(self->dismiss_window));
}

static gboolean dismiss_window_button_press_event(GtkWidget* widget,
                                                  GdkEventButton* event,
                                                  gpointer user_data) {
  auto* self = ALICE_APPLICATION(user_data);
  if (self->current_panel_id != nullptr) {
    auto* panel = static_cast<AlicePanel*>(
        g_hash_table_lookup(self->panels, self->current_panel_id));
    if (panel != nullptr) {
      gtk_widget_hide(GTK_WIDGET(panel->gtk_window));
      alice_notify_panel_hide(panel->request_id, panel->panel_id,
                              panel->view_id);
    }
    g_clear_pointer(&self->current_panel_id, g_free);
    gtk_widget_hide(GTK_WIDGET(self->dismiss_window));
  }
  return TRUE;
}

static void hide_current_panel(AliceApplication* self) {
  if (self->current_panel_id == nullptr) return;
  auto* panel = static_cast<AlicePanel*>(
      g_hash_table_lookup(self->panels, self->current_panel_id));
  if (panel != nullptr) {
    gtk_widget_hide(GTK_WIDGET(panel->gtk_window));
    alice_notify_panel_hide(panel->request_id, panel->panel_id,
                            panel->view_id);
  }
  g_clear_pointer(&self->current_panel_id, g_free);
  if (self->dismiss_window != nullptr) {
    gtk_widget_hide(GTK_WIDGET(self->dismiss_window));
  }
}

// ---------------------------------------------------------------------------
// Panel geometry
// ---------------------------------------------------------------------------

static void update_panel_window_geometry(AliceApplication* self,
                                         AlicePanel* panel) {
  GtkWindow* win = GTK_WINDOW(panel->gtk_window);

  AliceSurfacePlacementFFI placement = alice_layer_shell_panel_placement();
  if (panel->width > 0) {
    placement.width = static_cast<uint32_t>(panel->width);
  }
  if (panel->height > 0) {
    placement.height = static_cast<uint32_t>(panel->height);
  }

  // The Dart anchor is local to its source bar. Never infer a monitor from
  // virtual-desktop coordinates or fall back to the primary monitor.
  GdkMonitor* monitor = panel->monitor;
  if (monitor == nullptr) {
    return;
  }
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  const gint width = geometry.width;
  const gint height = geometry.height;
  if (g_strcmp0(panel->panel_id, "trayMenu") == 0) {
    // A dedicated usable-output surface leaves room for all Flutter submenus.
    // Transparent areas dismiss the menu; hiding it releases all input/focus.
    panel->output_x = 0;
    panel->output_y = 44;
    if (self->layer_shell_supported && gtk_layer_is_supported()) {
      gtk_layer_set_monitor(win, monitor);
      if (self->dismiss_window != nullptr) {
        gtk_layer_set_monitor(self->dismiss_window, monitor);
      }
      gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
      gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT, FALSE);
      gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_TOP, 0);
      gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_LEFT, 0);
      gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
      gtk_layer_set_keyboard_mode(win, GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND);
    } else {
      gtk_window_move(win, geometry.x, geometry.y + 44);
    }
    gtk_window_set_accept_focus(win, TRUE);
    gtk_widget_set_size_request(GTK_WIDGET(win), width, MAX(1, height - 44));
    gtk_window_resize(win, width, MAX(1, height - 44));
    return;
  }
  const gint relative_anchor_x = static_cast<gint>(panel->anchor_x);
  // On wlroots/Sway, layer-shell margins are measured from the edge of the
  // usable area (after exclusive zones), not the raw monitor origin.  The bar
  // has already claimed 44 px of exclusive zone at the top, so margin_top = 0
  // places the panel flush with the bar's bottom edge.
  gint margin_top = panel->panel_top_gap_px;
  margin_top = CLAMP(
      margin_top, 0,
      MAX(0, height - static_cast<gint>(placement.height)));
  const gboolean align_right = g_strcmp0(panel->alignment, "right") == 0;
  gint margin_left = 0;
  gint margin_right = 0;
  if (align_right) {
    margin_right = width - relative_anchor_x;
    margin_right = CLAMP(margin_right, 0, width);
    const gint placement_width = static_cast<gint>(placement.width);
    if (margin_right + placement_width > width) {
      margin_right = MAX(0, width - placement_width);
    }
  } else {
    const gint placement_width = static_cast<gint>(placement.width);
    margin_left = relative_anchor_x - (placement_width / 2);
    margin_left = CLAMP(margin_left, 0, MAX(0, width - placement_width));
  }

  panel->output_x = align_right
      ? width - margin_right - static_cast<gint>(placement.width)
      : margin_left;
  panel->output_y = 44 + margin_top;

  // Task editors and their Flutter popup routes need keyboard input, but must
  // not steal focus merely because the panel was opened from the bar.
  const gboolean editable_tasks = g_strcmp0(panel->panel_id, "tasks") == 0;
  gtk_window_set_accept_focus(win, editable_tasks);
  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    if (monitor != nullptr) {
      if (self->dismiss_window != nullptr) {
        gtk_layer_set_monitor(self->dismiss_window, monitor);
      }
      gtk_layer_set_monitor(win, monitor);
    }
    gtk_layer_set_keyboard_mode(win, editable_tasks
        ? GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND
        : GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT, !align_right);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT, align_right);
    gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_TOP, margin_top);
    gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_LEFT, margin_left);
    gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_RIGHT, margin_right);
  }

  gtk_widget_set_size_request(GTK_WIDGET(win),
                              static_cast<gint>(placement.width),
                              static_cast<gint>(placement.height));
  gtk_window_resize(win, static_cast<gint>(placement.width),
                    static_cast<gint>(placement.height));
}

static void update_notification_popup_geometry(AliceApplication* self,
                                               AliceNotificationPopup* popup) {
  GtkWindow* win = GTK_WINDOW(popup->gtk_window);
  AliceSurfacePlacementFFI popup_placement =
      alice_layer_shell_notification_popup_placement();

  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* monitor = primary_or_first_monitor(display);
  gint monitor_height = 720;
  if (monitor != nullptr) {
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    monitor_height = geometry.height;
    g_clear_object(&popup->monitor);
    popup->monitor = GDK_MONITOR(g_object_ref(monitor));
  }
  if (monitor != nullptr && self->layer_shell_supported &&
      gtk_layer_is_supported()) {
    gtk_layer_set_monitor(win, monitor);
  }

  // The popup Flutter view already pads its card list on all sides. Keep the
  // native surface flush with the screen edges so the first card's top margin
  // matches its right margin.
  const gint margin_top = 0;
  const gint popup_height = MAX(1, monitor_height - margin_top);
  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_TOP, margin_top);
    gtk_layer_set_margin(win, GTK_LAYER_SHELL_EDGE_RIGHT, 0);
  } else if (monitor != nullptr) {
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    gtk_window_move(
        win, geometry.x + geometry.width - static_cast<gint>(popup_placement.width),
        geometry.y + margin_top);
  }

  gtk_widget_set_size_request(GTK_WIDGET(popup->fl_view),
                              static_cast<gint>(popup_placement.width),
                              popup_height);
  gtk_widget_set_size_request(GTK_WIDGET(win),
                              static_cast<gint>(popup_placement.width),
                              popup_height);
  gtk_window_resize(win, static_cast<gint>(popup_placement.width), popup_height);
}

// ---------------------------------------------------------------------------
// Panel window delete-event (prevent destroy; hide instead)
// ---------------------------------------------------------------------------

static gboolean panel_window_delete_event(GtkWidget* widget, GdkEvent* event,
                                          gpointer user_data) {
  auto* panel = static_cast<AlicePanel*>(user_data);
  AliceApplication* self = panel->app;
  g_message("Alice panel '%s' close requested", panel->panel_id);
  if (self->current_panel_id != nullptr &&
      g_strcmp0(self->current_panel_id, panel->panel_id) == 0) {
    g_clear_pointer(&self->current_panel_id, g_free);
    if (self->dismiss_window != nullptr) {
      gtk_widget_hide(GTK_WIDGET(self->dismiss_window));
    }
  }
  gtk_widget_hide(widget);
  alice_notify_panel_hide(panel->request_id, panel->panel_id, panel->view_id);
  return TRUE;
}

// ---------------------------------------------------------------------------
// ensure_panel — create AlicePanel on first showPanel call for a given id
// ---------------------------------------------------------------------------

static AlicePanel* ensure_panel(AliceApplication* self, const gchar* panel_id) {
  auto* panel = static_cast<AlicePanel*>(
      g_hash_table_lookup(self->panels, panel_id));
  if (panel != nullptr) {
    return panel;
  }
  if (self->engine == nullptr) return nullptr;

  panel = g_new0(AlicePanel, 1);
  panel->panel_id = g_strdup(panel_id);
  panel->app = self;

  FlView* fl_view = fl_view_new_for_engine(self->engine);
  panel->fl_view = fl_view;

  GtkWindow* win = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  panel->gtk_window = GTK_APPLICATION_WINDOW(win);

  make_window_transparent(win);

  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(fl_view, &transparent);
  gtk_widget_set_hexpand(GTK_WIDGET(fl_view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(fl_view), TRUE);

  AliceSurfacePlacementFFI placement = alice_layer_shell_panel_placement();
  gtk_widget_set_size_request(GTK_WIDGET(fl_view),
                              static_cast<gint>(placement.width),
                              static_cast<gint>(placement.height));
  gtk_widget_show(GTK_WIDGET(fl_view));
  gtk_container_add(GTK_CONTAINER(win), GTK_WIDGET(fl_view));

  gtk_window_set_title(win, "alice-panel");

  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    configure_layer_shell_panel_window(win, nullptr);
  } else {
    configure_panel_fallback_window(win);
  }

  // Read the view ID now — it may already be assigned by fl_view_new_for_engine.
  // It is also refreshed in showPanel after gtk_widget_show_all, so we are safe
  // either way.  Do NOT realize or show here: realizing without a mapped window
  // causes Flutter to attempt GL context setup before a wl_surface exists,
  // which produces "Failed to setup compositor shaders" warnings.
  panel->view_id = fl_view_get_id(fl_view);

  g_signal_connect(win, "delete-event", G_CALLBACK(panel_window_delete_event),
                   panel);

  g_hash_table_insert(self->panels, g_strdup(panel_id), panel);
  return panel;
}

static AliceNotificationPopup* ensure_notification_popup(
    AliceApplication* self) {
  if (self->notification_popup != nullptr) {
    return self->notification_popup;
  }
  if (self->engine == nullptr) return nullptr;

  auto* popup = g_new0(AliceNotificationPopup, 1);
  popup->app = self;

  FlView* fl_view = fl_view_new_for_engine(self->engine);
  popup->fl_view = fl_view;

  GtkWindow* win = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  popup->gtk_window = GTK_APPLICATION_WINDOW(win);

  make_window_transparent(win);

  GdkRGBA transparent = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(fl_view, &transparent);
  gtk_widget_set_hexpand(GTK_WIDGET(fl_view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(fl_view), TRUE);

  AliceSurfacePlacementFFI placement =
      alice_layer_shell_notification_popup_placement();
  gtk_widget_set_size_request(GTK_WIDGET(fl_view),
                              static_cast<gint>(placement.width), 720);
  gtk_widget_show(GTK_WIDGET(fl_view));
  gtk_container_add(GTK_CONTAINER(win), GTK_WIDGET(fl_view));
  gtk_window_set_title(win, "alice-notification-popups");

  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* monitor = primary_or_first_monitor(display);
  popup->monitor = monitor == nullptr ? nullptr : GDK_MONITOR(g_object_ref(monitor));

  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    configure_layer_shell_notification_popup_window(win, monitor);
  } else {
    configure_notification_popup_fallback_window(win);
  }

  popup->view_id = fl_view_get_id(fl_view);
  self->notification_popup = popup;
  return popup;
}

// ---------------------------------------------------------------------------
// Platform method channel
// ---------------------------------------------------------------------------

static void platform_method_call_cb(FlMethodChannel* channel,
                                    FlMethodCall* method_call,
                                    gpointer user_data) {
  AliceApplication* self = ALICE_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "resolveTrayAnchor") == 0) {
    FlValue* view_value =
        args == nullptr ? nullptr : fl_value_lookup_string(args, "viewId");
    if (view_value == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "tray_anchor_failed", "Missing source view", nullptr));
      goto respond;
    }
    const int64_t view_id = static_cast<int64_t>(fl_value_get_int(view_value));
    FlValue* generation_value =
        args == nullptr ? nullptr : fl_value_lookup_string(args, "sourceGeneration");
    const uint64_t generation = generation_value == nullptr
        ? 0
        : static_cast<uint64_t>(fl_value_get_int(generation_value));
    AliceBar* bar = generation == 0 ? nullptr
                                    : find_bar_by_identity(self, view_id, generation);
    gint origin_x = 0;
    gint origin_y = 0;
    GdkMonitor* source_monitor = nullptr;
    AliceBar* source_bar = bar;
    if (bar == nullptr && generation == 0) {
      // A panel FlView can be a tray-input source (e.g. tray overflow items).
      // It has no generation of its own; resolve its source bar instead.
      AlicePanel* panel = find_panel_by_view_id(self, view_id);
      if (panel != nullptr && panel->source_bar != nullptr) {
        source_bar = panel->source_bar;
        origin_x = panel->output_x;
        origin_y = panel->output_y;
      }
    }
    if (source_bar != nullptr) source_monitor = source_bar->monitor;
    if (source_bar == nullptr || source_monitor == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "tray_anchor_failed", "Source monitor is unavailable", nullptr));
      goto respond;
    }
    FlValue* x_value = fl_value_lookup_string(args, "x");
    FlValue* y_value = fl_value_lookup_string(args, "y");
    const double x =
        origin_x + (x_value == nullptr ? 0 : fl_value_get_float(x_value));
    const double y =
        origin_y + (y_value == nullptr ? 0 : fl_value_get_float(y_value));
    GdkRectangle geometry;
    gdk_monitor_get_geometry(source_monitor, &geometry);
    // GDK geometry and Flutter logical positions share logical screen units.
    // Do not apply a second scale factor on mixed-DPI outputs.
    FlValue* result = fl_value_new_map();
    fl_value_set_string_take(result, "sourceViewId",
                             fl_value_new_int(source_bar->view_id));
    fl_value_set_string_take(
        result, "sourceGeneration",
        fl_value_new_int(static_cast<int64_t>(source_bar->generation)));
    fl_value_set_string_take(result, "x", fl_value_new_float(x));
    fl_value_set_string_take(result, "y", fl_value_new_float(y));
    fl_value_set_string_take(result, "screenX", fl_value_new_float(geometry.x + x));
    fl_value_set_string_take(result, "screenY", fl_value_new_float(geometry.y + y));
    fl_value_set_string_take(result, "width", fl_value_new_float(geometry.width));
    fl_value_set_string_take(result, "height",
                             fl_value_new_float(MAX(1, geometry.height - 44)));
    fl_value_set_string_take(result, "barHeight", fl_value_new_float(44));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "showPanel") == 0) {
    gboolean ok = FALSE;
    if (args != nullptr) {
      FlValue* panel_id_val = fl_value_lookup_string(args, "panelId");
      if (panel_id_val != nullptr) {
        const gchar* panel_id_str = fl_value_get_string(panel_id_val);
        FlValue* request_value = fl_value_lookup_string(args, "requestId");
        const uint32_t request_id =
            request_value == nullptr
                ? 0
                : static_cast<uint32_t>(fl_value_get_int(request_value));
        if (request_id < self->latest_panel_request_id) {
          response = FL_METHOD_RESPONSE(
              fl_method_success_response_new(fl_value_new_null()));
          goto respond;
        }
        self->latest_panel_request_id = request_id;
        FlValue* source_view_id_value =
            fl_value_lookup_string(args, "sourceViewId");
        FlValue* source_generation_value =
            fl_value_lookup_string(args, "sourceGeneration");
        if (source_view_id_value == nullptr ||
            source_generation_value == nullptr ||
            fl_value_get_int(source_generation_value) <= 0) {
          response = FL_METHOD_RESPONSE(fl_method_error_response_new(
              "panel_show_failed", "Missing source bar presentation", nullptr));
          goto respond;
        }
        AliceBar* source_bar = find_bar_by_identity(
            self,
            static_cast<int64_t>(fl_value_get_int(source_view_id_value)),
            static_cast<uint64_t>(fl_value_get_int(source_generation_value)));
        if (source_bar == nullptr) {
          response = FL_METHOD_RESPONSE(fl_method_error_response_new(
              "panel_show_failed", "Source bar presentation is unavailable",
              nullptr));
          goto respond;
        }
        FlValue* anchor_x_value = fl_value_lookup_string(args, "anchorX");
        FlValue* anchor_y_value = fl_value_lookup_string(args, "anchorY");
        FlValue* alignment_value = fl_value_lookup_string(args, "alignment");
        FlValue* width_value = fl_value_lookup_string(args, "width");
        FlValue* height_value = fl_value_lookup_string(args, "height");
        const double anchor_x =
            anchor_x_value == nullptr ? 0.0 : fl_value_get_float(anchor_x_value);
        const double anchor_y =
            anchor_y_value == nullptr ? 0.0 : fl_value_get_float(anchor_y_value);
        const double width =
            width_value == nullptr ? 0.0 : fl_value_get_float(width_value);
        const double height =
            height_value == nullptr ? 0.0 : fl_value_get_float(height_value);
        const gchar* alignment = alignment_value == nullptr
            ? "right"
            : fl_value_get_string(alignment_value);
        FlValue* include_bytes_value =
            fl_value_lookup_string(args, "includeTrayIconBytes");
        const gboolean include_bytes =
            include_bytes_value != nullptr &&
            fl_value_get_bool(include_bytes_value);
        FlValue* gap_value = fl_value_lookup_string(args, "panelTopGapPx");
        const gint panel_gap =
            gap_value != nullptr
                ? static_cast<gint>(fl_value_get_int(gap_value))
                : 0;

        // Reusing/resizing the notifications panel's secondary FlView across
        // dynamic height changes can wedge Flutter's Linux multi-view renderer.
        // Recreate that native panel view only when its requested size changes.
        if (g_strcmp0(panel_id_str, "notifications") == 0) {
          auto* existing = static_cast<AlicePanel*>(
              g_hash_table_lookup(self->panels, panel_id_str));
          if (existing != nullptr &&
              (existing->width != width || existing->height != height)) {
            gtk_widget_destroy(GTK_WIDGET(existing->gtk_window));
            g_hash_table_remove(self->panels, panel_id_str);
          }
        }

        AlicePanel* panel = ensure_panel(self, panel_id_str);
        if (panel == nullptr) {
          response = FL_METHOD_RESPONSE(fl_method_error_response_new(
              "panel_show_failed", "No active engine session", nullptr));
          goto respond;
        }
        panel->request_id = request_id;

        // Store geometry on the panel
        panel->anchor_x = anchor_x;
        panel->anchor_y = anchor_y;
        panel->width = width;
        panel->height = height;
        g_free(panel->alignment);
        panel->alignment = g_strdup(alignment);
        panel->include_icon_bytes = include_bytes;
        panel->panel_top_gap_px = panel_gap;
        g_clear_object(&panel->monitor);
        panel->monitor = source_bar->monitor == nullptr
            ? nullptr
            : GDK_MONITOR(g_object_ref(source_bar->monitor));
        panel->source_bar = source_bar;
        panel->source_view_id = source_bar->view_id;
        panel->source_generation = source_bar->generation;

        // Update current panel
        g_free(self->current_panel_id);
        self->current_panel_id = g_strdup(panel_id_str);

        // Hide any other visible panels
        GHashTableIter iter;
        gpointer key, value;
        g_hash_table_iter_init(&iter, self->panels);
        while (g_hash_table_iter_next(&iter, &key, &value)) {
          auto* other = static_cast<AlicePanel*>(value);
          if (g_strcmp0(other->panel_id, panel_id_str) != 0) {
            gtk_widget_hide(GTK_WIDGET(other->gtk_window));
          }
        }

        // Show the window at the correct size BEFORE notifying Dart, so that
        // the Wayland surface exists and the Flutter view reports the right
        // dimensions when Dart renders the first frame.
        update_panel_window_geometry(self, panel);
        // Keep the dismiss overlay disabled for the notifications panel while
        // investigating Linux multi-view geometry issues. Showing the overlay
        // can make panel failures look like input lockups, and the bounded
        // overlay experiment regressed notification-panel opening after popups.
        if (self->dismiss_window != nullptr &&
            g_strcmp0(panel_id_str, "notifications") != 0) {
          gtk_widget_show_all(GTK_WIDGET(self->dismiss_window));
        }
        gtk_widget_show_all(GTK_WIDGET(panel->gtk_window));
        if (g_strcmp0(panel_id_str, "trayMenu") == 0) {
          gtk_window_present(GTK_WINDOW(panel->gtk_window));
          gtk_widget_grab_focus(GTK_WIDGET(panel->fl_view));
        }

        // Refresh the view ID — in case it was not yet assigned before the
        // window was realized (fl_view_new_for_engine may defer registration).
        panel->view_id = fl_view_get_id(panel->fl_view);

        // Flush pending Wayland requests so the compositor sees the new
        // wl_surface before Flutter attempts to make the EGL context current.
        flush_display();

        // Notify Dart — engine renders into an already-visible, correctly-sized
        // view.
        alice_notify_panel_show(request_id, panel_id_str, panel->view_id,
                                include_bytes != FALSE, anchor_x, anchor_y,
                                width, height);
        ok = TRUE;
      }
    }
    response = ok ? FL_METHOD_RESPONSE(
                        fl_method_success_response_new(fl_value_new_null()))
                  : FL_METHOD_RESPONSE(fl_method_error_response_new(
                        "panel_show_failed", "Failed to show panel", nullptr));
  } else if (strcmp(method, "showNotificationPopups") == 0) {
    FlValue* gap_value =
        args == nullptr ? nullptr : fl_value_lookup_string(args, "panelTopGapPx");
    const gint panel_gap =
        gap_value != nullptr ? static_cast<gint>(fl_value_get_int(gap_value)) : 0;
    AliceNotificationPopup* popup = ensure_notification_popup(self);
    if (popup == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "popup_show_failed", "No active engine session", nullptr));
      goto respond;
    }
    popup->panel_top_gap_px = panel_gap;
    update_notification_popup_geometry(self, popup);
    gtk_widget_show_all(GTK_WIDGET(popup->gtk_window));
    popup->view_id = fl_view_get_id(popup->fl_view);
    flush_display();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_int(popup->view_id)));
  } else if (strcmp(method, "hideNotificationPopups") == 0) {
    if (self->notification_popup != nullptr) {
      gtk_widget_hide(GTK_WIDGET(self->notification_popup->gtk_window));
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method, "hidePanel") == 0) {
    FlValue* request_value =
        args == nullptr ? nullptr : fl_value_lookup_string(args, "requestId");
    FlValue* closed_value =
        args == nullptr ? nullptr : fl_value_lookup_string(args, "closedRequestId");
    if (request_value != nullptr) {
      const uint32_t request_id =
          static_cast<uint32_t>(fl_value_get_int(request_value));
      if (request_id < self->latest_panel_request_id) {
        response = FL_METHOD_RESPONSE(
            fl_method_success_response_new(fl_value_new_null()));
        goto respond;
      }
      self->latest_panel_request_id = request_id;
    }
    if (self->current_panel_id != nullptr) {
      AlicePanel* panel = static_cast<AlicePanel*>(
          g_hash_table_lookup(self->panels, self->current_panel_id));
      if (panel != nullptr && closed_value != nullptr &&
          panel->request_id !=
              static_cast<uint32_t>(fl_value_get_int(closed_value))) {
        response = FL_METHOD_RESPONSE(
            fl_method_success_response_new(fl_value_new_null()));
        goto respond;
      }
      hide_current_panel(self);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method, "quit") == 0) {
    // Explicit application shutdown, independent of output count.
    shutdown_session(self);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

respond:
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to send method response: %s", error->message);
  }
}

static void setup_platform_channels(AliceApplication* self) {
  if (self->platform_channel != nullptr || self->engine == nullptr) return;
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(self->engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();

  self->platform_channel = fl_method_channel_new(
      messenger, kPlatformChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->platform_channel,
                                            platform_method_call_cb,
                                            g_object_ref(self),
                                            g_object_unref);
}

// ---------------------------------------------------------------------------
// Fallback (non-layer-shell) single-window mode
// ---------------------------------------------------------------------------

static void create_fallback_window(AliceApplication* self) {
  ensure_session_created(self);
  GtkWindow* window = self->implicit_window;
  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* monitor = primary_or_first_monitor(display);

  // `layer_shell_supported` is the Rust probe. If it succeeded but the GTK
  // binding is missing, keep the bar-like fallback. Otherwise this is an
  // ordinary desktop session and the historical header-bar window applies.
  gboolean use_header_bar = TRUE;
  if (self->layer_shell_supported) {
    configure_bar_fallback_window(window, monitor);
    use_header_bar = FALSE;
  } else {
    gtk_window_set_default_size(window, 1280, 720);
  }

  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "alice");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  }

  gtk_widget_show_all(GTK_WIDGET(window));
  ensure_engine_started(self);
  detach_flutter_close_handler(GTK_WIDGET(window));
  gtk_widget_grab_focus(GTK_WIDGET(self->implicit_view));
  flush_display();

  auto* bar = g_new0(AliceBar, 1);
  bar->window = window;
  bar->fl_view = self->implicit_view;
  bar->monitor = monitor == nullptr ? nullptr : GDK_MONITOR(g_object_ref(monitor));
  bar->view_id = fl_view_get_id(self->implicit_view);
  bar->generation = self->next_generation++;
  bar->implicit = TRUE;
  bar->app = self;
  self->implicit_bar = bar;
  register_bar(self, bar);
  publish_bar_presentations(self);
  g_message("Alice fallback window created (view=%lld)",
            static_cast<long long>(bar->view_id));
}

// ---------------------------------------------------------------------------
// Session teardown
// ---------------------------------------------------------------------------

static void shutdown_session(AliceApplication* self) {
  if (self->shutting_down) return;
  self->shutting_down = TRUE;

  if (self->reconcile_source_id != 0) {
    g_source_remove(self->reconcile_source_id);
    self->reconcile_source_id = 0;
  }
  if (self->reconcile_retry_source_id != 0) {
    g_source_remove(self->reconcile_retry_source_id);
    self->reconcile_retry_source_id = 0;
  }
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) {
    if (self->monitor_added_handler != 0) {
      g_signal_handler_disconnect(display, self->monitor_added_handler);
      self->monitor_added_handler = 0;
    }
    if (self->monitor_removed_handler != 0) {
      g_signal_handler_disconnect(display, self->monitor_removed_handler);
      self->monitor_removed_handler = 0;
    }
  }

  g_message("Alice explicit shutdown requested (outputs=%u)",
            self->bars->len);
  hide_current_panel(self);
  if (self->notification_popup != nullptr) {
    gtk_widget_hide(GTK_WIDGET(self->notification_popup->gtk_window));
  }

  // Retire every presentation. Secondary windows are destroyed (views are
  // removed asynchronously); the implicit host is hidden.
  while (self->bars->len > 0) {
    auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, 0));
    retire_bar(self, bar);
  }
  publish_bar_presentations(self);

  // Release panel views so no dangling Flutter views remain.
  GList* panel_ids = g_hash_table_get_keys(self->panels);
  for (GList* item = panel_ids; item != nullptr; item = item->next) {
    auto* panel = static_cast<AlicePanel*>(
        g_hash_table_lookup(self->panels, item->data));
    if (panel != nullptr) gtk_widget_destroy(GTK_WIDGET(panel->gtk_window));
  }
  g_list_free(panel_ids);
  g_hash_table_remove_all(self->panels);

  release_session_hold(self);
  g_application_quit(G_APPLICATION(self));
}

// ---------------------------------------------------------------------------
// GApplication overrides
// ---------------------------------------------------------------------------

// Suppress spurious ATK CRITICAL messages that fire when Flutter's multi-view
// accessibility code calls atk_socket_embed() with a NULL plug_id for
// secondary FlViews.  This is a Flutter bug; we silence only that specific
// domain/level so genuine ATK issues are not hidden.
static void atk_log_suppress(const gchar* /*log_domain*/,
                             GLogLevelFlags /*log_level*/,
                             const gchar* /*message*/, gpointer /*user_data*/) {}

// Flutter on Wayland logs "Failed to setup compositor shaders, unable to make
// OpenGL context current" twice at startup when the FlView is first realized —
// the EGL surface isn't committed yet so the first shader-setup attempt fails,
// Flutter retries ~1 s later and succeeds.  The warning is harmless and
// unfixable from our side (it originates inside libflutter_linux_gtk.so).
static void flutter_compositor_warning_suppress(const gchar* log_domain,
                                                GLogLevelFlags log_level,
                                                const gchar* message,
                                                gpointer /*user_data*/) {
  if (message != nullptr && strstr(message, "compositor shaders") != nullptr) {
    return;  // swallow
  }
  g_log_default_handler(log_domain, log_level, message, nullptr);
}

static void alice_application_activate(GApplication* application) {
  g_log_set_handler("Atk", G_LOG_LEVEL_CRITICAL, atk_log_suppress, nullptr);
  g_log_set_handler(nullptr, G_LOG_LEVEL_WARNING,
                    flutter_compositor_warning_suppress, nullptr);

  AliceApplication* self = ALICE_APPLICATION(application);
  AliceLayerShellCapabilitiesFFI layer_shell =
      alice_layer_shell_detect_capabilities();
  self->layer_shell_supported = layer_shell.layer_shell_supported;

  if (self->layer_shell_supported && gtk_layer_is_supported()) {
    self->fallback_mode = FALSE;
    // The session must outlive every window: zero outputs is a valid state.
    begin_session(self);
    create_dismiss_window(self);
    GdkDisplay* display = gdk_display_get_default();
    if (display != nullptr) {
      self->monitor_added_handler = g_signal_connect(
          display, "monitor-added", G_CALLBACK(monitor_added_cb), self);
      self->monitor_removed_handler = g_signal_connect(
          display, "monitor-removed", G_CALLBACK(monitor_removed_cb), self);
    }
    // Initial enumeration goes through the same path as later changes.
    schedule_reconcile(self);
  } else {
    self->fallback_mode = TRUE;
    if (self->layer_shell_supported) {
      g_warning("Rust layer-shell probe succeeded but gtk-layer-shell is "
                "unavailable; using GTK fallback window");
    }
    create_fallback_window(self);
  }
}

static gboolean alice_application_local_command_line(GApplication* application,
                                                     gchar*** arguments,
                                                     int* exit_status) {
  AliceApplication* self = ALICE_APPLICATION(application);
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;
  return TRUE;
}

static void alice_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(alice_application_parent_class)->startup(application);
}

static void alice_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(alice_application_parent_class)->shutdown(application);
}

static void destroy_panel_window(gpointer data) {
  auto* panel = static_cast<AlicePanel*>(data);
  if (panel->gtk_window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(panel->gtk_window));
    panel->gtk_window = nullptr;
  }
}

static void alice_application_dispose(GObject* object) {
  AliceApplication* self = ALICE_APPLICATION(object);

  if (self->reconcile_source_id != 0) {
    g_source_remove(self->reconcile_source_id);
    self->reconcile_source_id = 0;
  }
  if (self->reconcile_retry_source_id != 0) {
    g_source_remove(self->reconcile_retry_source_id);
    self->reconcile_retry_source_id = 0;
  }
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) {
    if (self->monitor_added_handler != 0) {
      g_signal_handler_disconnect(display, self->monitor_added_handler);
      self->monitor_added_handler = 0;
    }
    if (self->monitor_removed_handler != 0) {
      g_signal_handler_disconnect(display, self->monitor_removed_handler);
      self->monitor_removed_handler = 0;
    }
  }

  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->platform_channel);
  g_clear_pointer(&self->current_panel_id, g_free);

  // Destroy panel views first so their FlView removals are requested while the
  // engine still exists.
  g_hash_table_foreach(self->panels, [](gpointer key, gpointer value,
                                        gpointer user_data) {
    destroy_panel_window(value);
  }, nullptr);
  g_clear_pointer(&self->panels, g_hash_table_destroy);

  if (self->notification_popup != nullptr) {
    gtk_widget_destroy(
        GTK_WIDGET(self->notification_popup->gtk_window));
    alice_notification_popup_free(self->notification_popup);
    self->notification_popup = nullptr;
  }

  // Retire remaining bars without scheduling reconciliation.
  self->shutting_down = TRUE;
  while (self->bars->len > 0) {
    auto* bar = static_cast<AliceBar*>(g_ptr_array_index(self->bars, 0));
    retire_bar(self, bar);
  }
  g_clear_pointer(&self->bars_by_view_id, g_hash_table_destroy);
  g_clear_pointer(&self->bars, g_ptr_array_unref);

  if (self->dismiss_window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(self->dismiss_window));
    self->dismiss_window = nullptr;
  }
  // The implicit view is never destroyed: the embedder rejects its removal and
  // the process is exiting anyway. Its host window is left to GTK teardown.
  self->implicit_window = nullptr;
  self->implicit_view = nullptr;
  self->engine = nullptr;

  G_OBJECT_CLASS(alice_application_parent_class)->dispose(object);
}

static void alice_application_class_init(AliceApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = alice_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      alice_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = alice_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = alice_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = alice_application_dispose;
}

static void alice_application_init(AliceApplication* self) {
  self->engine = nullptr;
  self->implicit_view = nullptr;
  self->implicit_window = nullptr;
  self->engine_started = FALSE;
  self->session_hold = FALSE;
  self->fallback_mode = FALSE;
  self->layer_shell_supported = FALSE;
  self->shutting_down = FALSE;
  self->platform_channel = nullptr;
  self->bars = g_ptr_array_new();
  self->bars_by_view_id = g_hash_table_new(g_int64_hash, g_int64_equal);
  self->implicit_bar = nullptr;
  self->next_generation = 1;
  self->panels = g_hash_table_new_full(g_str_hash, g_str_equal, g_free,
                                       alice_panel_free);
  self->notification_popup = nullptr;
  self->dismiss_window = nullptr;
  self->current_panel_id = nullptr;
  self->latest_panel_request_id = 0;
  self->reconcile_source_id = 0;
  self->reconcile_retry_source_id = 0;
  self->reconcile_retry_count = 0;
  self->monitor_added_handler = 0;
  self->monitor_removed_handler = 0;
}

AliceApplication* alice_application_new() {
  g_set_prgname(APPLICATION_ID);
  return ALICE_APPLICATION(g_object_new(alice_application_get_type(),
                                        "application-id", APPLICATION_ID,
                                        "flags", G_APPLICATION_NON_UNIQUE,
                                        nullptr));
}
