#include "voice_overlay.h"

#include <dlfcn.h>
#include <gdk/gdkwayland.h>
#include <gdk/gdkx.h>

namespace {
GtkWidget* overlay = nullptr;

struct WaylandLayer {
  using Setup = void (*)(GtkWindow*);
  using IntSetting = void (*)(GtkWindow*, int);
  using EdgeSetting = void (*)(GtkWindow*, int, int);
  using NamespaceSetting = void (*)(GtkWindow*, const char*);

  void* library = dlopen("libgtk-layer-shell.so.0", RTLD_LOCAL | RTLD_LAZY);
  gboolean (*supported)() = Resolve<gboolean (*)()>("gtk_layer_is_supported");
  Setup init = Resolve<Setup>("gtk_layer_init_for_window");
  IntSetting layer = Resolve<IntSetting>("gtk_layer_set_layer");
  IntSetting keyboard = Resolve<IntSetting>("gtk_layer_set_keyboard_mode");
  EdgeSetting anchor = Resolve<EdgeSetting>("gtk_layer_set_anchor");
  EdgeSetting margin = Resolve<EdgeSetting>("gtk_layer_set_margin");
  NamespaceSetting ns = Resolve<NamespaceSetting>("gtk_layer_set_namespace");

  template <typename T>
  T Resolve(const char* symbol) const {
    return library ? reinterpret_cast<T>(dlsym(library, symbol)) : nullptr;
  }

  bool SetUp(GtkWindow* window) const {
    if (!supported || !supported() || !init || !layer || !keyboard ||
        !anchor || !margin || !ns) return false;
    init(window);
    ns(window, "send-voice-overlay");
    layer(window, 3);  // GTK_LAYER_SHELL_LAYER_OVERLAY
    keyboard(window, 0);  // GTK_LAYER_SHELL_KEYBOARD_MODE_NONE
    anchor(window, 0, TRUE);  // left
    anchor(window, 2, TRUE);  // top
    margin(window, 0, 20);
    margin(window, 2, 36);
    return true;
  }
};

void ClickThrough(GtkWidget* widget, gpointer) {
  GdkWindow* surface = gtk_widget_get_window(widget);
  if (!surface) return;
  auto* empty = cairo_region_create();
  gdk_window_input_shape_combine_region(surface, empty, 0, 0);
  cairo_region_destroy(empty);
}

bool Flag(FlValue* item, const char* key) {
  FlValue* value = fl_value_lookup_string(item, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

void CloseWithParent(GtkWidget*, gpointer) {
  if (overlay) gtk_widget_destroy(overlay);
}

GtkWidget* MakeOverlay(GtkWindow* parent) {
  GtkWidget* widget = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  GtkWindow* window = GTK_WINDOW(widget);
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(parent));
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    static WaylandLayer shell;
    if (!shell.SetUp(window)) {
      gtk_widget_destroy(widget);
      return nullptr;
    }
  } else if (GDK_IS_X11_DISPLAY(display)) {
    gtk_window_set_keep_above(window, TRUE);
    gtk_window_stick(window);
    gtk_window_move(window, 20, 36);
  } else {
    gtk_widget_destroy(widget);
    return nullptr;
  }
  gtk_window_set_title(window, "SeND voice overlay");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_application(window, gtk_window_get_application(parent));
  g_signal_connect(widget, "realize", G_CALLBACK(ClickThrough), nullptr);
  g_signal_connect(widget, "destroy", G_CALLBACK(gtk_widget_destroyed), &overlay);
  g_signal_connect_object(parent, "destroy", G_CALLBACK(CloseWithParent),
                          widget, G_CONNECT_DEFAULT);
  gtk_widget_set_name(widget, "send-voice-overlay");
  auto* provider = gtk_css_provider_new();
  gtk_css_provider_load_from_data(provider,
      "#send-voice-overlay { background-color: #22242b; color: white; }",
      -1, nullptr);
  gtk_style_context_add_provider(gtk_widget_get_style_context(widget),
      GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(provider);
  return widget;
}
}  // namespace

bool send_voice_overlay(GtkWindow* parent, FlValue* participants) {
  if (!participants || fl_value_get_type(participants) != FL_VALUE_TYPE_LIST) {
    return false;
  }
  const size_t count = fl_value_get_length(participants);
  if (count == 0) {
    if (overlay) gtk_widget_destroy(overlay);
    return true;
  }
  if (!parent || count > 12) return false;
  if (!overlay) overlay = MakeOverlay(parent);
  if (!overlay) return false;
  GtkWidget* old = gtk_bin_get_child(GTK_BIN(overlay));
  if (old) gtk_widget_destroy(old);
  GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
  gtk_container_set_border_width(GTK_CONTAINER(box), 10);
  gtk_container_add(GTK_CONTAINER(overlay), box);
  for (size_t i = 0; i < count; i++) {
    FlValue* item = fl_value_get_list_value(participants, i);
    if (!item || fl_value_get_type(item) != FL_VALUE_TYPE_MAP) continue;
    FlValue* name = fl_value_lookup_string(item, "name");
    if (!name || fl_value_get_type(name) != FL_VALUE_TYPE_STRING) continue;
    GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
    GtkWidget* indicator = gtk_label_new(nullptr);
    gtk_label_set_markup(GTK_LABEL(indicator), Flag(item, "speaking")
        ? "<span foreground='#79df9f'>●</span>" : "<span foreground='#9c9eac'>●</span>");
    gtk_box_pack_start(GTK_BOX(row), indicator, FALSE, FALSE, 0);
    GtkWidget* label = gtk_label_new(fl_value_get_string(name));
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 22);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    gtk_box_pack_start(GTK_BOX(row), label, TRUE, TRUE, 0);
    if (Flag(item, "muted")) {
      GtkWidget* mic = gtk_image_new_from_icon_name(
          "microphone-sensitivity-muted-symbolic", GTK_ICON_SIZE_MENU);
      gtk_box_pack_end(GTK_BOX(row), mic, FALSE, FALSE, 0);
    }
    gtk_box_pack_start(GTK_BOX(box), row, FALSE, FALSE, 0);
  }
  gtk_widget_show_all(overlay);
  return true;
}
