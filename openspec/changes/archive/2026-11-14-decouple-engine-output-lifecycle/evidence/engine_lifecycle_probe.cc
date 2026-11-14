// Standalone feasibility probe for Flutter Linux embedder view lifecycle.
//
// It answers, at runtime and with a debug (assert-enabled) kernel:
//   1. Can a graphical engine be started without any view?
//   2. Are non-implicit views addable while an implicit view is alive?
//   3. Does destroying a non-implicit view keep the engine session alive?
//   4. Does hiding the implicit view's window (zero mapped outputs) keep it alive?
//   5. Can the implicit view be destroyed and the engine be reused afterwards?
//
// Build with the Flutter Linux public headers and libflutter_linux_gtk.so.

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstdarg>
#include <cstdio>

static FlEngine* g_engine = nullptr;
static FlView* g_implicit_view = nullptr;
static GtkWidget* g_implicit_window = nullptr;
static int g_step = 0;

static void log_msg(const char* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  std::fprintf(stderr, "[probe] ");
  std::vfprintf(stderr, fmt, ap);
  std::fprintf(stderr, "\n");
  std::fflush(stderr);
  va_end(ap);
}

static void first_frame_cb(FlView* view, gpointer user_data) {
  log_msg("FIRST-FRAME %s view_id=%lld", (const char*)user_data,
          (long long)fl_view_get_id(view));
}

static GtkWidget* make_window(const char* title) {
  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(window), title);
  gtk_window_set_default_size(GTK_WINDOW(window), 320, 120);
  gtk_window_move(GTK_WINDOW(window), 40 * g_step, 40 * g_step);
  return window;
}

static FlView* add_view(GtkWidget* window, const char* label, gboolean implicit) {
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_enable_impeller(project, FALSE);
  FlView* view = nullptr;
  if (implicit) {
    view = fl_view_new(project);
  } else {
    view = fl_view_new_for_engine(g_engine);
  }
  g_signal_connect(view, "first-frame", G_CALLBACK(first_frame_cb), (gpointer)label);
  GdkRGBA bg = {0.1, 0.1, 0.2, 1.0};
  fl_view_set_background_color(view, &bg);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(window);
  gtk_widget_realize(GTK_WIDGET(view));
  log_msg("created %s view window=%s view_id=%lld", implicit ? "implicit" : "secondary",
          label, (long long)fl_view_get_id(view));
  return view;
}

static gboolean step_cb(gpointer user_data) {
  g_step++;
  switch (g_step) {
    case 1: {
      log_msg("STEP 1: create implicit view + engine (first view attachment)");
      g_implicit_window = make_window("implicit");
      g_implicit_view = add_view(g_implicit_window, "implicit", TRUE);
      g_engine = fl_view_get_engine(g_implicit_view);
      log_msg("engine=%p implicit_view_id=%lld", (void*)g_engine,
              (long long)fl_view_get_id(g_implicit_view));
      break;
    }
    case 2: {
      log_msg("STEP 2: add secondary (non-implicit) view");
      GtkWidget* w = make_window("secondary");
      add_view(w, "secondary", FALSE);
      break;
    }
    case 3: {
      log_msg("STEP 3: destroy secondary view");
      GList* list = gtk_window_list_toplevels();
      for (GList* l = list; l != nullptr; l = l->next) {
        GtkWindow* win = GTK_WINDOW(l->data);
        if (g_strcmp0(gtk_window_get_title(win), "secondary") == 0) {
          gtk_widget_destroy(GTK_WIDGET(win));
          break;
        }
      }
      g_list_free(list);
      log_msg("secondary destroyed; implicit view id=%lld",
              (long long)fl_view_get_id(g_implicit_view));
      break;
    }
    case 4: {
      log_msg("STEP 4: hide implicit window (begin zero mapped outputs)");
      gtk_widget_hide(g_implicit_window);
      break;
    }
    case 5:
    case 6: {
      log_msg("STEP %d: still hidden (holding zero mapped outputs)", g_step);
      break;
    }
    case 7: {
      log_msg("STEP 7: show implicit window again");
      gtk_widget_show_all(g_implicit_window);
      break;
    }
    case 8: {
      log_msg("STEP 8: add fresh secondary view after zero-output period");
      GtkWidget* w = make_window("fresh-control");
      add_view(w, "fresh-control", FALSE);
      break;
    }
    case 9: {
      log_msg("STEP 9: destroy implicit view host window (final-view destruction)");
      gtk_widget_destroy(g_implicit_window);
      g_implicit_window = nullptr;
      g_implicit_view = nullptr;
      break;
    }
    case 10: {
      log_msg("STEP 10: add a fresh view after implicit destruction (engine reuse)");
      GtkWidget* w = make_window("after-implicit");
      add_view(w, "after-implicit", FALSE);
      break;
    }
    case 11: {
      log_msg("STEP 11: exit main loop");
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

  // Attempt 0: prove that no public API starts a graphical engine headlessly.
  // Uncommenting the following would not link:
  //   fl_engine_new(project); fl_engine_start(engine, &error);
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  FlEngine* engine_without_view = fl_engine_new(project);
  log_msg("fl_engine_new produced %p with no view; no public start API exists",
          (void*)engine_without_view);
  g_object_unref(engine_without_view);

  log_msg("starting steps (debug kernel, asserts enabled)");
  g_timeout_add_seconds(3, step_cb, nullptr);
  gtk_main();
  log_msg("main loop finished");
  return 0;
}
