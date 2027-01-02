"""GNOME's proxy settings and its HTTP stack; needs python3-gi and Soup 3."""
import json
import sys
import time

import gi

gi.require_version('Soup', '3.0')
from gi.repository import Gio, GLib, Soup  # noqa: E402

SCHEMA = 'org.gnome.system.proxy'


def read():
    settings, http = Gio.Settings.new(SCHEMA), Gio.Settings.new(f'{SCHEMA}.http')
    mode = settings.get_string('mode')
    detail = {
        'manual': f"{http.get_string('host')}:{http.get_int('port')}",
        'auto': settings.get_string('autoconfig-url'),
    }.get(mode, '')
    return {'on': mode != 'none', 'detail': detail}


def say(value):
    print(json.dumps(value), flush=True)


def watch():
    last = read()
    say(last)
    watched = [Gio.Settings.new(SCHEMA), Gio.Settings.new(f'{SCHEMA}.http')]

    def changed(*_):
        nonlocal last
        now = read()
        if now != last:
            last = now
            say(now)

    for settings in watched:
        settings.connect('changed', changed)
        settings.list_keys() if hasattr(settings, 'list_keys') else None
        for key in settings.props.settings_schema.list_keys():
            settings.get_value(key)
    GLib.MainLoop().run()


def ask(url):
    context = GLib.MainContext.default()
    number = 0
    while True:
        while context.iteration(False):
            pass
        number += 1
        session = Soup.Session(timeout=3)
        message = Soup.Message.new('GET', f'{url}{number}')
        try:
            answer = session.send_and_read(message, None).get_data().decode()
            say({'answer': answer if message.get_status() == 200 else None})
        except GLib.Error:
            say({'answer': None})
        time.sleep(0.1)


def clear():
    Gio.Settings.new(SCHEMA).set_string('mode', 'none')
    Gio.Settings.sync()


{'watch': watch, 'clear': clear, 'ask': lambda: ask(sys.argv[2])}[sys.argv[1]]()
