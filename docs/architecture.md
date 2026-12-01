<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Architecture

This page is a map of how Eyot is put together and why.

## Processes

```
 scripts, services, eyotctl          Plasma and system services            Plasma panel
          |                          (MPRIS, osdService, UPower, BlueZ,    +----------------+
          | D-Bus Eyot1              NetworkManager, PipeWire, ...)        | Eyot Island    |
          v                                     | signals only             | widget (QML)   |
 +--------------------------- eyot (host, always running) ------------+   +-------+--------+
 |  D-Bus adaptor --> ApiService --> IslandModel <-- built-in sources  |<--------+ Eyot1.Panel:
 |                                       |                             |           SetAnchor, Hidden
 |                       qml/logic/*.mjs: queue, presenter, layout     |
 |                                       v                             |
 |   IslandView per screen  -->  QQuickWindow + LayerShellQt overlay   |
 +---------------------------------------------------------------------+
        ^ watches ~/.config/eyot/*.json
        |
 eyot-settings (separate process: QApplication + Kirigami) writes settings.json and presets
```

| Process | What it is | Why |
|---|---|---|
| `eyot` | `QGuiApplication` + `QQmlApplicationEngine`; owns the bus name `io.github.eyotisland.Eyot`, the activities, the windows and the built-in sources. A second instance exits. | A separate host can draw over windows and outside panels, crash without taking the shell down, and be installed per user. |
| `eyot-settings` | The settings window; `eyot --settings` hands over to it. | The always-running host never links QtWidgets or Kirigami. |
| `eyotctl` | Command-line client (QCoreApplication + QtDBus). | Correct `a{sv}` typing for shell scripts, owner tokens across calls. |
| Panel widget | Optional plasmoid that reserves a place in a panel and reports it. | The island can follow a widget anywhere in a top panel while staying its own window. |

Starting: an autostart entry at login, or D-Bus activation on the first API call, or an optional
systemd user unit.

## Modules inside the host

| Layer | Where | Does |
|---|---|---|
| Names | `config.pri` | Bus name, interface, paths and binary names, each defined once. |
| API | `dbus/*.xml`, `src/eyot/apiservice.*`, `payload.*`, `ratelimit.*`, `pathcheck.*` | Generated adaptor; size, depth and rate limits; owners and tokens; targeted signals. Limits keep a careless or hostile client from flooding the island. |
| Model | `qml/core/IslandModel.qml` | The single entry for clients and built-in sources; one deadline timer. |
| Logic | `qml/logic/*.mjs` | Pure functions with the time as an argument: validation, queue and ranking, presenter, layout, springs, tokens, settings schema. Tested headless, so the rules need no display and the same code runs in the host and in the settings preview. |
| Views | `qml/views/`, `qml/components/`, `shaders/` | Island view per screen: shapes, slots, springs, dissolve, viscous split and merge, context menu. Springs give motion that can be retargeted mid-flight, and the viscous shader makes a split look like one blob dividing. |
| Window | `src/eyot/islandsurface.*`, `shaperegion.*`, `placement.*` | Constant-size overlay layer surface per screen (resizing one during an animation flashes stretched frames); input mask and blur region from the shapes; screen top, top panel or widget anchor. |
| Sources | `qml/sources/<group>/`, `src/eyot/sources/` | Turn system events into activities through the model, like any client. `DBusWatch`, `DBusNameWatch` and `ObjectManagerWatch` deliver signals to QML. Sources subscribe to signals and never poll, so an idle island does no work. |
| Configuration | `src/eyot/configstore.*`, `qml/host/config.mjs` | Reads and watches `settings.json`, presets and the Plasma colour scheme; resolves `auto` tokens. |
| Debug | `src/eyot/debugservice.*` (only with `EYOT_DEBUG=1`) | Counters (frames, animations, timers, mask updates) and simulated input for tests. |

## How an event becomes a shape

1. Arrival. A client calls `Show`, `Update`, `End` or `Flash`, or a built-in source receives a
   D-Bus signal (for example MPRIS `PropertiesChanged`).
2. Checking. The adaptor checks types, size and rate. The model sanitises text, checks paths and
   icons, records the owner and enforces the caps. A rejected call changes nothing.
3. Ranking. The queue orders activities by priority, relevance, kind and age, merges ones with the
   same merge key, and keeps transients (HUDs, flashes) apart from ongoing activities.
4. Presenting. For each screen the presenter computes the view (`idle`, `compact`, `minimal`,
   `expanded`, `hud`, `hidden`), the primary activity, the circles and the target geometry.
   Pointer events (hover, click, wheel) go through the same function.
5. Drawing. The island view animates width, height and radius to the targets with springs and
   dissolves the content. The input mask and the blur region are set at the start and at the end
   of the transition, never per frame.
6. Rest. When the springs settle, nothing runs. The next deadline (a timeout, a minute boundary
   for the clock) is the only armed timer.

Signals go back the same way: a button press becomes `ActionInvoked` for the activity's owner, and
`ActivityClosed` tells it why the activity left.

## Why it is built this way

- Overlay window, not a plasmoid. Cards and HUDs must grow over windows and past the panel. A
  layer-shell surface on the overlay layer can do that, and the input mask lets clicks beside the
  shapes reach what is underneath.
- Constant surface size. Resizing a layer surface during an animation flashes stretched frames, so
  the shape animates inside a fixed surface.
- Logic in plain JavaScript modules. The rules can be tested without a display, with the time
  injected, and the same code runs in the host and in the settings preview.
- Springs as fitted curves. They give spring motion with retargeting without a per-frame physics
  loop, and durations follow Plasma's animation speed.
- Events, not polling. Every source subscribes to signals. At rest there are no frames and no
  timers apart from the clock.
- Extensions out of process. Third-party content comes through the public D-Bus API, so a faulty
  extension cannot crash the island.
- qmake. It is present wherever the Qt 6 development files are, and the build needs nothing else.
- Per-user install. Eyot installs and uninstalls without root, and D-Bus activation starts it on the
  first API call.

## Files at run time

| Path | Written by | Content |
|---|---|---|
| `~/.config/eyot/settings.json` | settings window | Behaviour, active preset, token overrides |
| `~/.config/eyot/presets/*.json` | settings window | User presets |
| `~/.local/state/eyot/` | host, eyotctl | Pause state, OSD restore record, diagnostics, eyotctl tokens |
| `~/.cache/eyot/covers/` | host | Remote cover art (only if allowed) |

## Tests and performance

`make check` builds and runs the C++ unit tests (the `autotests/` directories and `tests/media`,
`tests/dbuswatch`, `tests/devices`, `tests/network`, `tests/panel`) and the API tests
(`tests/api/run.sh`), which drive the real host with `eyotctl` on a private D-Bus daemon without
service activation. The QML tests run without a build, headless, with `qmltestrunner`:

```sh
tests/logic/run.sh                    # logic and view rules (tests/logic, tests/visual)
tests/logic/run.sh tst_queue.qml      # one file
tests/logic/run.sh --lint             # qmllint over qml/ and the tests first
```

The idle performance suite in `tests/perf/` is not part of `make check`. It starts a private D-Bus
daemon and a headless KWin, runs each scenario against a fresh host, and reads CPU time, wake-ups
and memory from `/proc`:

```sh
qmake6 && make
tests/perf/run.sh build --label mine
tests/perf/run.sh build --quick --only idle,transitions --presets glass
python3 tests/perf/perf.py compare perf-results/perf-before.json perf-results/perf-mine.json
```

It checks that:

- At rest there are no frames (a shown clock repaints once a minute), no running animations, about
  0.1 % of one CPU or less and at most about one wake-up per second.
- Transitions are smooth on a 60 Hz output: frame cost stays under the 16.7 ms refresh period and
  no refresh is skipped.
- Memory does not grow over 1000 show, update and end cycles.

The published numbers come from a disposable Plasma 6.7 Wayland session with software rendering,
which is a pessimistic setting for frame cost and memory. The host reports its counters (frames,
animations, timers, mask updates) through the debug interface when started with `EYOT_DEBUG=1`.
