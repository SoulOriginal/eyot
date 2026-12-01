<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Built-in sources

Built-in sources are QML components inside the host. They publish activities through
the same model calls as D-Bus clients, so every queue rule, limit and sanitising step applies to
them too. This page describes the conventions for adding one.

## Add your own source

There are two ways. Most content should come from outside: a script or a service of your own
that talks to the island over D-Bus. It needs no build of Eyot, any language works, and a fault in
it cannot take the island down. Write a built-in source only when the content belongs in Eyot
for everyone and the events are on a bus or in the kernel.

### From outside: eyotctl, D-Bus or Python

An external source watches whatever it likes and turns it into activities with the API
([api.md](api.md)): `Show` an ongoing activity, `Update` it, `End` it; `Flash` a short heads-up.

1. Pick a stable id with your own prefix (`backup.nightly`, not `eyot.*`); calling `Show` again
   with the same id replaces the activity instead of adding one.
2. Pick a `kind` (`progress`, `timer`, `call`, `generic`...) and a `priority` (`low` to
   `critical`). Use `mergeKey` for values that change quickly.
3. Always `End` what you show, with a status (`success`, `error`, `cancelled`).
4. Listen for `ActionInvoked` (buttons) and `ActivityClosed` (the user dismissed it, it expired)
   on the same connection, or set a `token` to reach the activity from later processes.

With `eyotctl` in a shell script, for example a backup job started by a systemd timer:

```sh
#!/bin/sh
id=backup.nightly
set -- Documents Pictures Music
total=$# n=0
eyotctl show --id "$id" --kind progress --icon drive-harddisk --title "Backup" \
    --subtitle "Starting" --progress 0 --priority low
for dir; do
    if ! rsync -a "$HOME/$dir" /mnt/backup/; then
        eyotctl end "$id" --status error --subtitle "Failed: $dir" --dismiss-after 10
        exit 1
    fi
    n=$((n + 1))
    eyotctl update "$id" --progress "$((100 * n / total))%" --subtitle "$dir"
done
eyotctl end "$id" --status success --subtitle "Done" --dismiss-after 4
```

`eyotctl` stores an owner token for every activity it creates, so the separate `update` and `end`
calls may change it. Without `eyotctl`, call the interface directly:

```sh
gdbus call --session --dest io.github.eyotisland.Eyot --object-path /io/github/eyotisland/Eyot \
    --method io.github.eyotisland.Eyot1.Flash \
    "{'icon': <'folder-sync'>, 'title': <'Sync finished'>, 'mergeKey': <'mysync.state'>}"
```

From Python with Gio (PyGObject), as a long-running watcher that keeps one connection, owns its
activities and receives their signals; `bound` removes the activity if the process dies:

```python
from gi.repository import Gio, GLib

NAME, PATH, IFACE = "io.github.eyotisland.Eyot", "/io/github/eyotisland/Eyot", "io.github.eyotisland.Eyot1"
bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

def call(method, signature, *args):
    return bus.call_sync(NAME, PATH, IFACE, method, GLib.Variant(signature, args),
                         None, Gio.DBusCallFlags.NONE, 5000, None)

def on_action(_c, _s, _p, _i, _m, params):
    activity, action = params.unpack()
    if action == "pause":
        print("pause requested for", activity)

bus.signal_subscribe(NAME, IFACE, "ActionInvoked", PATH, None, Gio.DBusSignalFlags.NONE, on_action)
call("Show", "(sa{sv})", "render.scene", {
    "kind": GLib.Variant("s", "progress"),
    "title": GLib.Variant("s", "Rendering"),
    "progress": GLib.Variant("d", 0.0),
    "bound": GLib.Variant("b", True),
    "actions": GLib.Variant("aa{sv}", [{"id": GLib.Variant("s", "pause"),
                                        "label": GLib.Variant("s", "Pause")}]),
})
# ... call("Update", "(sa{sv})", "render.scene", {"progress": GLib.Variant("d", 0.5)}) as work goes on
GLib.MainLoop().run()
```

Ready-to-run versions are in [examples/](../examples/) (shell with `eyotctl`, shell with `gdbus`,
Python). Start your source with the session (an autostart entry or a systemd user unit); the island
is started by D-Bus activation on the first call. Never type `a{sv}` values by hand in shell
strings when a key needs a specific type (`countdown` is `x`, `progress` is `d`); `eyotctl` does
that for you.

### Inside the host: a built-in QML source

1. Create `qml/sources/<group>/<Name>.qml` with an `EyotSource` (see
   [Writing a source](#writing-a-source)) and list it in `qml/sources/<group>/manifest.json`; a new
   group is added to the group list of `SourceManager.qml` and, if it has C++ parts, to
   `src/eyot/sources/sources.pri`.
2. Subscribe to events only: `DBusWatch` for signals and properties, `DBusNameWatch` for services
   that come and go, `ObjectManagerWatch` for services that publish objects. Keep the decisions in
   a pure `.mjs` module next to it so that they can be tested without a bus.
3. Declare `sources.<id>.enabled` and every option with its default in `qml/logic/schema.mjs`,
   add a control for each option to the Sources page of the settings window
   (`qml/settings/fields.mjs`), and describe the source in the list of sources in [README.md](../README.md).
4. Add tests (`tests/logic/tst_*.qml` for the rules, mocks on a private bus for the D-Bus side),
   run `make qmllint`, re-run qmake so that the new files are embedded, and check it live in a
   Plasma session.

## Layout

```
qml/sources/
  EyotSource.qml          base type of every source
  SourceManager.qml       loads the sources listed in the manifests
  media/manifest.json     one manifest per group
  system/manifest.json
  activity/manifest.json
  devices/manifest.json
  network/manifest.json
  extras/manifest.json    KDE Connect, Night Light, system health, Plasma Vault
  <group>/<Source>.qml    the sources themselves
src/eyot/sources/
  sources.pri             shared C++ helpers; includes <group>/<group>.pri if present
  <group>/<group>.pri     C++ parts of a group (QML types with QML_ELEMENT join Eyot.Host)
```

A manifest is a JSON array of `{"id": "<sourceId>", "file": "<File>.qml"}` entries, the file
relative to the group directory. A missing or empty manifest means an empty group. The QML files
and manifests are embedded in the host's resources; re-run qmake after adding files.

## Writing a source

```qml
import QtQuick
import ".."

EyotSource {
    id: source
    sourceId: "example"                 // settings key sources.example, caller builtin:example

    // What the source knows about the session, merged into the model's environment.
    environment: ({ status: { example: true } })

    function somethingHappened() {
        show("main", { kind: "generic", title: "Something happened" });   // id eyot.example.main
    }

    onActionInvoked: (id, actionId) => console.log(id, actionId)
    onClosed: (id, reason) => console.log(id, reason)
}
```

- `sourceId` matches `[a-z][A-Za-z0-9]{0,31}` and the manifest id. Activity ids are
  `eyot.<sourceId>[.<localId>]`; the `eyot.` prefix is reserved for built-in sources.
- `show(localId, props)`, `update(localId, props)`, `end(localId, options)` and `flash(props)` call
  the model with caller `builtin:<sourceId>`. They return what the model returns (`""` or `false`
  on failure, with `lastError` set). `endAll()` ends every ongoing activity of the source.
- `sourceSettings` is `settings.sources.<sourceId>`. The user's priority for the source
  (`settings.priorities.<sourceId>`) and a numeric `timeout` option override what the source
  passes.
- `environment` keys are merged across sources; `status` and `privacy` objects are merged key by
  key. Known keys: `dnd`, `fullscreen`, `sharing`, `privacy: {microphone, camera, screen}`,
  `status: {...}` (the three-part status cluster), `clockEpoch`.
- Notifications for the source's activities arrive as `actionInvoked(id, actionId)`,
  `closed(id, reason)` and `wheel(id, steps)`.

## Lifecycle

`SourceManager` creates a source while `settings.sources.<sourceId>.enabled` is not `false` and
destroys it when the user turns it off, ending its activities first. The settings schema
(`qml/logic/schema.mjs`) declares each source's options and defaults; every option also needs a
control in the settings window (`qml/settings/fields.mjs` and the Sources page; the test
`tst_settings_pages` fails for an option without one). A problem a source cannot solve goes to
`Host.report("<source>", "<message>")`: the settings window lists it under About → Problems,
and reports of the OSD source also appear next to its options.

## Rules

- No polling. React to D-Bus signals (use `DBusWatch` and `DBusNameWatch` from `Eyot.Host`, and
  `ObjectManagerWatch` for services that publish their objects through
  `org.freedesktop.DBus.ObjectManager`, such as BlueZ and UDisks2), file notifications or kernel
  events. Timers run only while something visible changes and stop
  on their own.
  The only exception is the system health source: free space and temperatures
  have no events, so it reads them on a worker thread every 5 minutes and every 60 seconds, and
  only while the user has turned it on (it is off by default).
- Never block the GUI thread: D-Bus calls are asynchronous, files are read on worker threads.
- Validate everything that comes from other processes as untrusted input; the model sanitises
  text, but paths, numbers and enumerations are the source's job.
- Built-in sources follow the same limits as clients, except the per-owner limit of 8 activities.
- Built-in sources may also set keys that are unknown to clients: `playing`, `expandable`,
  `position` and `length` (media playback in ms, finite and ≥ 0) and `maximum` (the top of an
  over-full HUD scale, e.g. 1.5 for a volume that goes to 150 %; their `progress` may then go
  past 1). Any well-formed action id of a built-in activity reaches its source, also ids that
  are not among its buttons (media `raise`, `seek:<0..1>`).

## Example: the clock source

`qml/sources/system/ClockWatch.qml` (`sources.clock`) watches for wall-clock jumps (resume from
suspend, NTP steps, manual changes) with the `WallClock` type from `src/eyot/sources/wallclock.h`
and bumps `clockEpoch` in the environment. The model re-arms its deadline timer and the views
re-arm their clock timers; nothing runs between jumps.

## Example: the extras group

`qml/sources/extras/` keeps the bus side and the rules apart, so the rules are tested without a
bus: `KdeConnect.qml`, `NightLight.qml`, `Health.qml` and `Vault.qml` talk to D-Bus (or to the
`HealthProbe` worker) and feed `*Core.qml`, which decides what to show with the pure functions of
`kdeconnect.mjs`, `nightlight.mjs`, `health.mjs` and `vault.mjs` (`tests/logic/tst_extras_*.qml`).
Their C++ helpers live in `src/eyot/sources/extras/` with unit tests in its `autotests/`:
`NotificationTap` (KDE Connect's call notification, on a bus connection of its own),
`LocalFiles` (which received files may be opened) and `HealthProbe`.

For demonstrations without the real services, `EYOT_DEBUG=1` together with
`EYOT_VAULT_SERVICE=<bus name>` makes the vault source follow a fake Plasma Vault service, and
`EYOT_HEALTH_SYSFS=<directory>` makes the health source read temperatures from a fake sysfs tree.
