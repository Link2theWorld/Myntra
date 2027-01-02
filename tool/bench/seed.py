"""The data folder a run starts from."""

import json
import pathlib
import shutil
import sqlite3

UUID = "6f1a7c34-0a5e-4d0f-9f0c-2f5a3a5d1c77"
DATABASE = "database.sqlite"
PREFERENCES = "shared_preferences.json"
FIRST = 1001
PLACES = ["美国 洛杉矶", "日本 东京", "新加坡", "德国 法兰克福", "英国 伦敦", "韩国 首尔"]


def preferences(**app):
    """A person past the first run, connected on every start."""
    patch = app.pop("patch", {})
    current = app.pop("current", None)
    config = {
        "currentProfileId": current,
        "hotKeyActions": [],
        "appSettingProps": {
            "locale": "zh",
            "acceptedDisclaimerVersion": 99,
            "homeTipsShown": True,
            "autoRun": True,
            "autoUpdate": False,
            "openLogs": True,
            "sidebarExpanded": True,
            "hideIp": True,
            **app,
        },
        "themeProps": {"themeMode": "light"},
        "windowGeometry": {"width": 1100, "height": 760, "left": 60, "top": 50},
        "patchClashConfig": {"mode": "global", "log-level": "error", **patch},
    }
    return {
        "flutter.version": 1,
        "flutter.upgradeVersion": 8,
        "flutter.config": json.dumps(config, ensure_ascii=False),
    }


def write_preferences(home, **app):
    home = pathlib.Path(home)
    home.mkdir(parents=True, exist_ok=True)
    (home / PREFERENCES).write_text(
        json.dumps(preferences(**app), ensure_ascii=False), encoding="utf-8"
    )


def server_name(index):
    return f"{PLACES[index % len(PLACES)]} {index + 1:04d}"


def profile(servers, port, online):
    lines = ["proxies:"]
    lines += [
        f"  - {{name: '{server_name(index)}', type: vless, "
        f"server: 127.0.{index // 250}.{index % 250 + 1}, port: {port}, "
        f"uuid: {UUID}, udp: true}}"
        for index in range(servers)
    ]
    line = f"IP-CIDR,203.0.113.10/32,{server_name(0)}" if online else ""
    lines += ["rules:", *[f"  - '{rule}'" for rule in (line, "MATCH,DIRECT") if rule]]
    return "\n".join(lines) + "\n"


def add_profiles(home, servers, port, online=False):
    """Puts a subscription of each size in [servers] into a database the app
    itself made, and returns the id of the first.

    In rule mode an [online] one takes only the record address down the line
    and lets the Core carry everything else out directly.
    """
    home = pathlib.Path(home)
    (home / "profiles").mkdir(exist_ok=True, mode=0o700)
    database = sqlite3.connect(home / DATABASE)
    with database:
        database.execute("DELETE FROM profiles")
        for index, count in enumerate(servers):
            key = FIRST + index
            label = f"线路{index + 1}"
            path = home / "profiles" / f"{key}.yaml"
            path.write_text(profile(count, port, online), encoding="utf-8")
            path.chmod(0o600)
            database.execute(
                'INSERT INTO profiles (id, type, label, url, extend_type, '
                "auto_update_duration_millis, auto_update, selected_map, "
                'unfold_set, "order") VALUES '
                "(?, 'file', ?, '', 'standard', 86400000, 0, '{}', '[]', ?)",
                (key, label, index),
            )
    database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    database.close()
    return FIRST


def copy(source, target):
    shutil.rmtree(target, ignore_errors=True)
    shutil.copytree(source, target, symlinks=True)


def clean(folder):
    shutil.rmtree(folder, ignore_errors=True)
    pathlib.Path(folder).mkdir(parents=True)
