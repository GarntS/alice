// Layer-shell retarget prototype for the approved immortal-implicit-view model.
//
// Verifies under Sway:
//   1. implicit-view host window as a layer-shell bar on monitor A
//   2. a second layer-shell bar with a non-implicit view on monitor B
//   3. disabling monitor B (GDK monitor-removed) then retiring its bar
//   4. creating and re-enabling outputs while the session stays alive
//   5. retargeting the implicit host with gtk_layer_set_monitor while mapped
//   6. hide / retarget-while-hidden / show on a returning output
//
// Uses swaymsg (SWAYSOCK must be set) to mutate topology.

#include <flutter_linux/flutter_linux.h>
#include <gtk-layer-shell.h>
#include <gtk/gtk.h>

#include <cstdarg>
#include <cstdio>
#include <stdlib.h>

static FlEngine* g_engine = nullptr;
static FlView* g_implicit_view = nullptr;
static GtkWidget* g_implicit_window = nullptr;
static GtkWidget* g_secondary_window = nullptr;
static int g_step = 0;
static int g_retries = 0;

static void log_msg(const char* fmt, ...);

static gboolean monitor_usable(GdkMonitor* monitor) {
  if (monitor == nullptr) return FALSE;
  GdkRectangle geometry = {};
  gdk_monitor_get_geometry(monitor, &geometry);
  return geometry.width > 100 && geometry.height > 100;
}

// Re-run the current step once more after the timeout if the topology has not
// settled yet.
static gboolean retry_step(const char* why) {
  if (++g_retries > 6) {
    log_msg("giving up waiting for %s", why);
    g_retries = 0;
    return FALSE;
  }
  log_msg("waiting for %s (retry %d)", why, g_retries);
  g_step--;
  return TRUE;
}

static void log_msg(const char* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  std::fprintf(stderr, "[rebind] ");
  std::vfprintf(stderr, fmt, ap);
  std::fprintf(stderr, "\n");
  std::fflush(stderr);
  va_end(ap);
}

static void run_sway(const char* command) {
  g_autofree gchar* argv = g_strdup_printf("swaymsg %s", command);
  log_msg("swaymsg %s", command);
  int status = system(argv);
  log_msg("swaymsg status=%d", status);
}

static void dump_monitors(const char* when) {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) {
    log_msg("%s: no display", when);
    return;
  }
  const gint count = gdk_display_get_n_monitors(display);
  log_msg("%s: monitor count=%d", when, count);
  for (gint i = 0; i < count; ++i) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle geometry = {};
    gdk_monitor_get_geometry(monitor, &geometry);
    log_msg("%s: monitor[%d]=%p model=%s primary=%d geometry=%dx%d+%d+%d", when, i,
            static_cast<void*>(monitor), gdk_monitor_get_model(monitor),
            gdk_monitor_is_primary(monitor), geometry.width, geometry.height,
            geometry.x, geometry.y);
  }
}

static GdkMonitor* monitor_at(gint index) {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || index >= gdk_display_get_n_monitors(display)) {
    return nullptr;
  }
  return gdk_display_get_monitor(display, index);
}

static void configure_layer_bar(GtkWidget* window, GdkMonitor* monitor) {
  gtk_layer_init_for_window(GTK_WINDOW(window));
  gtk_layer_set_namespace(GTK_WINDOW(window), "alice-bar-probe");
  gtk_layer_set_layer(GTK_WINDOW(window), GTK_LAYER_SHELL_LAYER_TOP);
  gtk_layer_set_keyboard_mode(GTK_WINDOW(window),
                              GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_BOTTOM, FALSE);
  gtk_layer_auto_exclusive_zone_enable(GTK_WINDOW(window));
  gtk_layer_set_respect_close(GTK_WINDOW(window), TRUE);
  if (monitor != nullptr) {
    gtk_layer_set_monitor(GTK_WINDOW(window), monitor);
  }
  GdkRectangle geometry = {1280, 800, 0, 0};
  if (monitor != nullptr) gdk_monitor_get_geometry(monitor, &geometry);
  gtk_window_set_default_size(GTK_WINDOW(window), geometry.width, 44);
  gtk_window_resize(GTK_WINDOW(window), geometry.width, 44);
  gtk_window_set_resizable(GTK_WINDOW(window), FALSE);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
}

static void resize_for_monitor(GtkWidget* window, GdkMonitor* monitor) {
  GdkRectangle geometry = {1280, 800, 0, 0};
  if (monitor != nullptr) gdk_monitor_get_geometry(monitor, &geometry);
  if (monitor != nullptr) gtk_layer_set_monitor(GTK_WINDOW(window), monitor);
  gtk_widget_set_size_request(GTK_WIDGET(window), geometry.width, 44);
  gtk_window_resize(GTK_WINDOW(window), geometry.width, 44);
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) gdk_display_flush(display);
}

static void first_frame_cb(FlView* view, gpointer user_data) {
  log_msg("FIRST-FRAME %s view_id=%lld", (const char*)user_data,
          (long long)fl_view_get_id(view));
}

static gboolean delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                gpointer user_data) {
  log_msg("DELETE-CLOSE requested for %s (prevented)", (const char*)user_data);
  return TRUE;
}

static FlView* attach_view(GtkWidget* window, const char* label, gboolean implicit,
                           GdkMonitor* monitor) {
  configure_layer_bar(window, monitor);
  FlView* view = nullptr;
  if (implicit) {
    g_autoptr(FlDartProject) project = fl_dart_project_new();
    fl_dart_project_set_enable_impeller(project, FALSE);
    view = fl_view_new(project);
  } else {
    view = fl_view_new_for_engine(g_engine);
  }
  g_signal_connect(view, "first-frame", G_CALLBACK(first_frame_cb),
                   (gpointer)label);
  GdkRGBA bg = {0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &bg);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb),
                   (gpointer)label);
  gtk_widget_show_all(window);
  gtk_widget_realize(GTK_WIDGET(view));
  log_msg("attached %s view_id=%lld", label, (long long)fl_view_get_id(view));
  return view;
}

static void monitor_added_cb(GdkDisplay* display, GdkMonitor* monitor,
                             gpointer user_data) {
  log_msg("SIGNAL monitor-added %p", static_cast<void*>(monitor));
  dump_monitors("after monitor-added");
}

static void monitor_removed_cb(GdkDisplay* display, GdkMonitor* monitor,
                               gpointer user_data) {
  log_msg("SIGNAL monitor-removed %p", static_cast<void*>(monitor));
  dump_monitors("after monitor-removed");
}

static void log_implicit_size(const char* when) {
  if (g_implicit_window == nullptr) return;
  GtkAllocation allocation = {};
  gtk_widget_get_allocation(g_implicit_window, &allocation);
  log_msg("%s: implicit window allocation=%dx%d mapped=%d", when,
          allocation.width, allocation.height,
          gtk_widget_get_mapped(g_implicit_window));
}

static gboolean step_cb(gpointer user_data) {
  g_step++;
  switch (g_step) {
    case 1: {
      log_msg("STEP 1: implicit layer bar on monitor 0");
      dump_monitors("startup");
      GdkDisplay* display = gdk_display_get_default();
      g_signal_connect(display, "monitor-added", G_CALLBACK(monitor_added_cb),
                       nullptr);
      g_signal_connect(display, "monitor-removed",
                       G_CALLBACK(monitor_removed_cb), nullptr);
      g_implicit_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
      g_implicit_view =
          attach_view(g_implicit_window, "implicit", TRUE, monitor_at(0));
      g_engine = fl_view_get_engine(g_implicit_view);
      log_msg("engine=%p", static_cast<void*>(g_engine));
      break;
    }
    case 2: {
      log_msg("STEP 2: secondary layer bar on monitor 1");
      dump_monitors("before secondary");
      GdkMonitor* monitor = monitor_at(1);
      if (!monitor_usable(monitor)) {
        if (g_retries == 0) run_sway("create_output HEADLESS-2");
        retry_step("second monitor geometry");
        break;
      }
      g_retries = 0;
      g_secondary_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
      attach_view(g_secondary_window, "secondary", FALSE, monitor);
      break;
    }
    case 3: {
      log_msg("STEP 3: disable second output while both bars are mapped");
      dump_monitors("before disable");
      run_sway("output HEADLESS-2 disable");
      dump_monitors("after disable");
      if (g_secondary_window != nullptr) {
        log_msg("retiring secondary bar window after output loss");
        gtk_widget_destroy(g_secondary_window);
        g_secondary_window = nullptr;
      }
      log_implicit_size("after secondary retirement");
      break;
    }
    case 4: {
      log_msg("STEP 4: re-enable output, retarget implicit host while mapped");
      run_sway("output HEADLESS-2 enable");
      dump_monitors("after enable");
      GdkMonitor* monitor = monitor_at(1);
      if (!monitor_usable(monitor)) {
        retry_step("re-enabled monitor geometry");
        break;
      }
      g_retries = 0;
      GdkRectangle geometry = {};
      gdk_monitor_get_geometry(monitor, &geometry);
      log_msg("retargeting implicit host to monitor=%p geometry=%dx%d",
              static_cast<void*>(monitor), geometry.width, geometry.height);
      resize_for_monitor(g_implicit_window, monitor);
      log_implicit_size("after retarget to monitor 1");
      break;
    }
    case 5: {
      log_msg("STEP 5: retarget implicit host back to monitor 0 while mapped");
      dump_monitors("before retarget back");
      GdkMonitor* monitor = monitor_at(0);
      if (!monitor_usable(monitor)) {
        retry_step("first monitor geometry");
        break;
      }
      g_retries = 0;
      GdkRectangle geometry = {};
      gdk_monitor_get_geometry(monitor, &geometry);
      log_msg("retargeting implicit host back to monitor=%p geometry=%dx%d",
              static_cast<void*>(monitor), geometry.width, geometry.height);
      resize_for_monitor(g_implicit_window, monitor);
      log_implicit_size("after retarget to monitor 0");
      break;
    }
    case 6: {
      log_msg("STEP 6: hide implicit host (zero mapped outputs)");
      dump_monitors("before hide");
      gtk_widget_hide(g_implicit_window);
      log_implicit_size("after hide");
      break;
    }
    case 7: {
      log_msg("STEP 7: disable second output while host is hidden");
      run_sway("output HEADLESS-2 disable");
      dump_monitors("outputs disabled");
      break;
    }
    case 8: {
      log_msg("STEP 8: re-enable output, retarget while hidden, then show");
      run_sway("output HEADLESS-2 enable");
      dump_monitors("outputs enabled");
      GdkMonitor* monitor = monitor_at(1);
      if (!monitor_usable(monitor)) {
        retry_step("re-enabled monitor geometry for hidden retarget");
        break;
      }
      g_retries = 0;
      resize_for_monitor(g_implicit_window, monitor);
      log_implicit_size("after hidden retarget");
      gtk_widget_show_all(g_implicit_window);
      log_implicit_size("after show");
      log_msg("implicit host shown again");
      break;
    }
    case 9: {
      log_msg("STEP 9: add a fresh secondary view on monitor 0");
      GdkMonitor* monitor = monitor_at(0);
      if (!monitor_usable(monitor)) {
        retry_step("first monitor geometry for fresh view");
        break;
      }
      g_retries = 0;
      g_secondary_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
      attach_view(g_secondary_window, "post-rebind", FALSE, monitor);
      break;
    }
    case 10: {
      log_msg("STEP 10: exit");
      gtk_main_quit();
      return G_SOURCE_REMOVE;
    }
    default:
      break;
  }
  return G_SOURCE_CONTINUE;
}

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  if (!gtk_layer_is_supported()) {
    log_msg("gtk-layer-shell unavailable");
    return 2;
  }
  g_timeout_add_seconds(3, step_cb, nullptr);
  gtk_main();
  log_msg("done");
  return 0;
}
