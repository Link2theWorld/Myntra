import json, os, subprocess, sys, threading, time
from gi.repository import Gio, GLib
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
def call(name, path, iface, method, args=None):
    return bus.call_sync(name, path, iface, method, args, None, Gio.DBusCallFlags.NONE, 5000, None)
def shell(js):
    return call('org.gnome.Shell', '/org/gnome/Shell', 'org.gnome.Shell', 'Eval', GLib.Variant('(s)', (js,))).unpack()[1]
def rect():
    return [int(v) for v in shell("(() => { let r = global.get_window_actors().map(a => a.meta_window).find(w => w.get_title() == 'Myntra Stage').get_frame_rect(); return '' + r.x + ' ' + r.y + ' ' + r.width + ' ' + r.height; })()").strip('"').split()]
app = subprocess.Popen([os.environ['STAGE_APP']], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
lines = []
threading.Thread(target=lambda: [lines.append(l.strip()) for l in app.stdout], daemon=True).start()
time.sleep(6)
shell('Main.overview.hide()'); time.sleep(1)
print('[bar] device', shell("""(() => { const C = imports.gi.Clutter; const seat = (global.stage.get_context ? global.stage.get_context().get_backend() : C.get_default_backend()).get_default_seat(); globalThis.mouse = seat.create_virtual_device(C.InputDeviceType.POINTER_DEVICE); return '' + globalThis.mouse; })()"""), flush=True)
spot = [0.0, 0.0]
def place(x, y):
    spot[:] = [x, y]; shell(f'globalThis.mouse.notify_absolute_motion(imports.gi.GLib.get_monotonic_time(), {x}, {y})')
move = lambda x, y: place(spot[0] + x, spot[1] + y)
button = lambda down: shell(f'globalThis.mouse.notify_button(imports.gi.GLib.get_monotonic_time(), 1, {1 if down else 0})')
def to(x, y):
    place(x, y); time.sleep(.2); place(x + 1, y); time.sleep(1.5)
def click(n=1):
    for _ in range(n): button(True); time.sleep(.04); button(False); time.sleep(.08)
    time.sleep(.8)
say = lambda *a: print('[bar] gnome', *a, flush=True)
def shot(name):
    call('org.gnome.Shell.Screenshot', '/org/gnome/Shell/Screenshot', 'org.gnome.Shell.Screenshot', 'Screenshot', GLib.Variant('(bbs)', (True, False, os.getcwd() + f'/out/gnome-{name}.png')))
def under(when):
    say(when, shell("""(() => { const p = global.get_pointer(); const a = global.stage.get_actor_at_pos(imports.gi.Clutter.PickMode.REACTIVE, p[0], p[1]); const names = []; for (let x = a; x; x = x.get_parent()) names.push('' + (x.name || x.style_class || x.constructor.name)); return 'at ' + p.slice(0, 2).join(',') + ' modals ' + Main.modalCount + ' overview ' + Main.overview.visible + ' grab ' + global.stage.get_grab_actor() + ' over ' + names.join(' < '); })()"""))
shot('first')
a = rect(); say('rect', a, 'focus', shell("'' + (global.display.focus_window && global.display.focus_window.get_title())"))
to(a[0] + 400, a[1] + 20); under('before'); shot('before'); button(True); time.sleep(.6); under('pressed')
for _ in range(20): move(5.0, 4.0); time.sleep(.06)
button(False); time.sleep(.6); b = rect(); say('drag moved by', b[0] - a[0], b[1] - a[1])
under('released'); to(b[0] + 150, b[1] + 20); under('hole'); click(); say('clicked hole')
to(b[0] + 400, b[1] + 20); time.sleep(.6); click(2); c = rect(); say('double click', b[2:], 'to', c[2:])
to(c[0] + 400, c[1] + 20); time.sleep(.6); click(2); c = rect(); say('and back to', c[2:])
to(c[0] + 400, c[1] + 200); click(); say('clicked body')
call('org.gnome.Shell.Screenshot', '/org/gnome/Shell/Screenshot', 'org.gnome.Shell.Screenshot', 'Screenshot', GLib.Variant('(bbs)', (False, False, os.getcwd() + '/out/gnome.png')))
app.stdin.write('quit\n'); app.stdin.flush(); time.sleep(1); app.kill()
print('\n'.join(lines))

