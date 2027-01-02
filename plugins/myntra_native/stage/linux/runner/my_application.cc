#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

// GTK drops anything above 512 without a word.
static const int kIconSize = 256;

struct _MyApplication {
  GtkApplication parent_instance;
  const MyntraNativeTable* native;
  gboolean has_window;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void set_icon(GtkWindow* window) {
  g_autoptr(GError) error = nullptr;
  g_autofree gchar* program = g_file_read_link("/proc/self/exe", &error);
  if (program == nullptr) {
    return;
  }
  g_autofree gchar* folder = g_path_get_dirname(program);
  g_autofree gchar* path = g_build_filename(folder, "data", "icon.png", nullptr);
  g_autoptr(GdkPixbuf) icon =
      gdk_pixbuf_new_from_file_at_size(path, kIconSize, kIconSize, nullptr);
  if (icon != nullptr) {
    gtk_window_set_icon(window, icon);
  }
}

// Hidden, and the library shows it once there is something to see. The interface
// already runs by then, for which the view has to be realized.
static void make_window(MyApplication* self, gchar** arguments) {
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  set_icon(window);
  // The interface draws the title bar. Whether the window has one of its own cannot
  // be changed any more once it is realized.
  gtk_window_set_titlebar(window, gtk_fixed_new());

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_realize(GTK_WIDGET(view));
  self->native->attach_window(window, view);

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// For the first start and for every one after it, which hands its command line over
// and leaves.
static void start(MyApplication* self, gchar** arguments,
                  const gchar* activation) {
  if (!self->has_window) {
    self->has_window = TRUE;
    make_window(self, arguments);
  }
  self->native->deliver(arguments, g_strv_length(arguments), activation);
}

// Implements GApplication::activate, for a desktop that starts it over D-Bus.
static void my_application_activate(GApplication* application) {
  gchar* none[] = {nullptr};
  start(MY_APPLICATION(application), none, nullptr);
}

// Implements GApplication::command_line.
static int my_application_command_line(GApplication* application,
                                       GApplicationCommandLine* command_line) {
  g_auto(GStrv) arguments =
      g_application_command_line_get_arguments(command_line, nullptr);
  const gchar* activation =
      g_application_command_line_getenv(command_line, "XDG_ACTIVATION_TOKEN");
  if (activation == nullptr) {
    activation =
        g_application_command_line_getenv(command_line, "DESKTOP_STARTUP_ID");
  }
  // The first one is the program itself.
  start(MY_APPLICATION(application), arguments + (arguments[0] == nullptr ? 0 : 1),
        activation);
  return 0;
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new(const MyntraNativeTable* native) {
  // The desktop finds the icon by this name.
  g_set_prgname(APPLICATION_ID);

  MyApplication* self = MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id", APPLICATION_ID, "flags",
      G_APPLICATION_HANDLES_COMMAND_LINE | G_APPLICATION_SEND_ENVIRONMENT,
      nullptr));
  self->native = native;
  return self;
}
