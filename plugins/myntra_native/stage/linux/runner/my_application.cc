#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  const MyntraNativeTable* native;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static bool in_title(double x, double y) {
  return y < 40 && (x < 100 || x >= 200);
}

static void pressed(GtkGestureMultiPress* gesture, int count, double x, double y,
                    gpointer window) {
  g_print("press %d at %.0f %.0f title %d\n", count, x, y, in_title(x, y));
  if (!in_title(x, y)) {
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_DENIED);
    return;
  }
  gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
  if (count == 2) {
    if (gtk_window_is_maximized(GTK_WINDOW(window))) {
      gtk_window_unmaximize(GTK_WINDOW(window));
    } else {
      gtk_window_maximize(GTK_WINDOW(window));
    }
  }
}

static void dragged(GtkGestureDrag* gesture, double by_x, double by_y,
                    gpointer window) {
  double x = 0, y = 0;
  gtk_gesture_drag_get_start_point(gesture, &x, &y);
  if (!in_title(x, y) ||
      !gtk_drag_check_threshold(GTK_WIDGET(window), 0, 0, by_x, by_y)) {
    return;
  }
  const GdkEvent* event = gtk_gesture_get_last_event(
      GTK_GESTURE(gesture), gtk_gesture_single_get_current_sequence(
                                GTK_GESTURE_SINGLE(gesture)));
  double root_x = 0, root_y = 0;
  gdk_event_get_root_coords(event, &root_x, &root_y);
  root_x -= by_x;
  root_y -= by_y;
  g_print("drag from %.0f %.0f\n", x, y);
  gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
  gtk_window_begin_move_drag(GTK_WINDOW(window), GDK_BUTTON_PRIMARY,
                             static_cast<int>(root_x), static_cast<int>(root_y),
                             gdk_event_get_time(event));
  gtk_event_controller_reset(GTK_EVENT_CONTROLLER(gesture));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 700, 400);

  gtk_window_set_title(window, "Myntra Stage");
  // KWin draws its own title bar above a window without one, unless the window says
  // that it does that itself.
  GtkWidget* none = gtk_fixed_new();
  gtk_window_set_titlebar(window, none);
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      css, "window, decoration { box-shadow: none; margin: 0; border: none; border-radius: 0; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(css), 700);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));
  self->native->attach_window(window, view);
  GtkGesture* press = gtk_gesture_multi_press_new(GTK_WIDGET(window));
  GtkGesture* drag = gtk_gesture_drag_new(GTK_WIDGET(window));
  gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(press),
                                             GTK_PHASE_CAPTURE);
  gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(drag),
                                             GTK_PHASE_CAPTURE);
  gtk_gesture_group(press, drag);
  g_signal_connect(press, "pressed", G_CALLBACK(pressed), window);
  g_signal_connect(drag, "drag-update", G_CALLBACK(dragged), window);

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  self->native->deliver(self->dart_entrypoint_arguments,
                        g_strv_length(self->dart_entrypoint_arguments),
                        g_getenv("XDG_ACTIVATION_TOKEN"));
  *exit_status = 0;

  return TRUE;
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new(const MyntraNativeTable* native) {
  g_set_prgname(APPLICATION_ID);

  MyApplication* self = MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id", APPLICATION_ID, "flags",
      G_APPLICATION_NON_UNIQUE, nullptr));
  self->native = native;
  return self;
}
