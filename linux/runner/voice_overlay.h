#pragma once

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// A local desktop surface, never a game hook. Passing an empty list hides it.
bool send_voice_overlay(GtkWindow* parent, FlValue* participants);
