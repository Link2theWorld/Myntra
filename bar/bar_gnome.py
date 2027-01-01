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
R = 'org.gnome.Mutter.RemoteDesktop'
session = call(R, '/org/gnome/Mutter/RemoteDesktop', R, 'CreateSession').unpack()[0]
S = R + '.Session'
call(R, session, S, 'Start')
move = lambda x, y: call(R, session, S, 'NotifyPointerMotionRelative', GLib.Variant('(dd)', (x, y)))
button = lambda down: call(R, session, S, 'NotifyPointerButton', GLib.Variant('(ib)', (272, down)))
def to(x, y):
    px, py = [float(v) for v in shell("global.get_pointer().slice(0,2).join(' ')").strip('"').split()]
    move(x - px, y - py); time.sleep(.3)
def click(n=1):
    for _ in range(n): button(True); time.sleep(.04); button(False); time.sleep(.08)
    time.sleep(.8)
say = lambda *a: print('[bar] gnome', *a, flush=True)
a = rect(); say('rect', a, 'focus', shell("'' + (global.display.focus_window && global.display.focus_window.get_title())"))
to(a[0] + 400, a[1] + 20); button(True); time.sleep(.1)
for _ in range(10): move(10.0, 8.0); time.sleep(.03)
button(False); time.sleep(.6); b = rect(); say('drag moved by', b[0] - a[0], b[1] - a[1])
to(b[0] + 150, b[1] + 20); click(); say('clicked hole')
to(b[0] + 400, b[1] + 20); time.sleep(.6); click(2); c = rect(); say('double click', b[2:], 'to', c[2:])
to(c[0] + 400, c[1] + 20); time.sleep(.6); click(2); c = rect(); say('and back to', c[2:])
to(c[0] + 400, c[1] + 200); click(); say('clicked body')
call('org.gnome.Shell.Screenshot', '/org/gnome/Shell/Screenshot', 'org.gnome.Shell.Screenshot', 'Screenshot', GLib.Variant('(bbs)', (False, False, os.getcwd() + '/out/gnome.png')))
app.stdin.write('quit\n'); app.stdin.flush(); time.sleep(1); app.kill()
print('\n'.join(lines))

