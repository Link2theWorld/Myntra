# bench

Measures the desktop app as a person gets it against an earlier build, on
GitHub's machines. It takes the machine over (it installs the Helper, opens the
tunnel and cuts the network), so it refuses to run anywhere else.

## Run it

Push to `mintnc/speed` with the two builds and the jobs to run in `plan.json`.
A ref that starts with `concord-v` is measured as its published package, any
other is built first. Results are kept for 14 days as `speed-<system>-<job>`:

```
gh run download <run> -D results
python3 tool/bench/bench.py report results
```

| Command | Measures | On |
|---|---|---|
| `boot` | start to window, first screen, first request through the line, last change; quitting. `--profiles 1 50` for two sizes | `ship` |
| `idle` | writes, wakeups, processor and memory while nobody touches the app. `--hidden`, `--traffic <seconds between requests>` | `ship` |
| `ui` | every frame of the scenes in `scenes.py`; frames under a hidden window | `hand` |
| `calls` | requests to the Core, writes and frames of each action; with `--rebuilds` what Flutter builds again | `hand`, `hand-debug` |
| `look` | pictures and words of each screen, to write scenes by | `hand` |

`ship` is the published program. `hand` is the same source with
`app/main_concord.dart` as its entry, which presses and scrolls from inside.

## Read it

- Builds take turns on one machine in one job. `--groups 2 --turns 10` runs each
  build twice ten times; the two medians of one build differ by the noise.
- A difference counts past 5% and past twice the noise. Where the noise itself
  is past 5%, the number is only for reading.
- Counts have no noise: one more is one too many.
- Never compare times of two jobs, they may have had different processors.
- Linux and Windows runners have no graphics card, so drawing there is done by
  the processor. Compare it between builds and never with the 8 ms a frame
  has. The same goes for the processor time of a window that is shown.
- The first screen is the first picture with half the detail of the last one.
- The line ends in `node.py` on the same machine, so no distance is measured.
