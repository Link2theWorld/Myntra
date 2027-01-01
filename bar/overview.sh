#!/bin/bash
ask() { gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell -m org.gnome.Shell.Eval "$1" 2>&1; }
state='(() => { const o = Main.overview, l = Main.layoutManager; return [l._startingUp, o.visible, o._shown, o.animationInProgress, Main.modalCount, Main.actionMode, Main.sessionMode.hasOverview, global.display.focus_window ? global.display.focus_window.get_title() : null].join(" "); })()'
watch() { for _ in $(seq "$1"); do echo "$SECONDS $(ask "$state")"; sleep .5; done; }
echo "--- as it comes"; watch 12
echo "--- hide: $(ask 'Main.overview.hide()')"; watch 6
echo "--- with a window"; python3 -c "
import gi; gi.require_version('Gtk','3.0')
from gi.repository import Gtk
w=Gtk.Window(title='plain'); w.set_default_size(500,300); w.show_all(); Gtk.main()" & sleep 2; watch 4
echo "--- hide again: $(ask 'Main.overview.hide()')"; watch 6
echo "--- toggle: $(ask 'Main.overview.toggle()')"; watch 6
