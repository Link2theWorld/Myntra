# Leak rig

Finds out whether the app lets anything go out directly, past the server, on a
machine with no TUN and no kill switch: only the system proxy. It changes the
hosts file, the system proxy and the phone's DNS, so it runs on a disposable
GitHub runner and nowhere else.

## Run it

Edit `run.json` and push the branch the `leak` workflow listens to.

| Key | Meaning |
| --- | --- |
| `systems` | the versions to run on `linux`, `windows`, `macos` and `android`: `released` and `dev`, whose commits are in `plan.py`, or a name of `refs` |
| `refs` | `{"name": {"desktop": "<full commit>", "phone": "<full commit>"}}` |
| `only` | keys of `rig/paths.py` for a `"<system> <version>"`, comma separated; the others walk every path |
| `walk` | false leaves only the upgrades |
| `upgrades` | the desktops to update a connected app on, with real installers, see `rig/upgrade.py` |
| `phone_walks` | `idle`, never connected, `changes`, everything while connected, and `upgrade`, a new version over a connected one |
| `idle_minutes` | how long the phone is left alone |

A built app is kept for 30 days and built again only when `driver.dart`, an entry
point or a build script changes. `rig/report.py <folder>` puts the results of
several runs in one table.

## What is real and what is not

The recorder, the nodes and the subscription server all run on the runner. Made-up
names in the hosts file lead to them, because apps do not send loopback or LAN
addresses through a system proxy. A node answers `via-A` for the recorder itself,
so a request that reaches the recorder went out directly, always.

Two programs that follow the system proxy ask without a pause: Chrome, and the
system's own HTTP stack (GIO, WinINet, URLSession). Every path begins with both of
them heard through a node and ends with the recorder shown to still hear them;
`proxy_cleared_outside` takes the proxy away on purpose, and if the recorder
hears nothing then, no other result of that run counts.

`FLUTTER_TEST=1` makes the app take every administrator prompt as turned down.

## As an acceptance test

Name the commit to check in `refs` and in `systems`. Any version named there
fails its job where a path does not do as it should; `released` and `dev` only
report, and on Linux run with `rig/patient_wait.c`.

`expects` in `rig/paths.py` is what each path must do: `blocked` allows no direct
request at all, `open` is a path where the user asked for it and the network has
to be back in five seconds with no proxy left behind, `arrives` starts
disconnected and must end connected. `ends_connected` is whether the app must be
connected at the end, `None` where either will do.

Only `driver.dart` and the two entry points know the app's code. After a rewrite,
make them answer the same commands; the rig does not change.
