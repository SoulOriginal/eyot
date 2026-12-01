<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Eyot: a dynamic island for KDE Plasma 6

Eyot is an island-style status indicator for KDE Plasma 6 on Wayland, similar in spirit to the
Dynamic Island on recent iPhones. A small pill sits at the top centre of the screen and shows what
is going on right now: the music that is playing, volume and brightness changes, download and build
progress, timers, the microphone or camera in use, Bluetooth devices, network changes and calls
from your phone. It changes shape with spring animations and opens into a card with buttons when
you hover over it or click it. When nothing happens it is a clock, a plain pill or nothing at all.

Any script can put its own content into the island through a D-Bus API or the `eyotctl` command.
Everything installs into your home directory, without root.

[Русская версия](README.ru.md)

![Eyot on a Plasma desktop: a music pill with the time in the middle, the card with playback controls, the volume HUD, a "Headphones connected" notice, a tea timer that splits off into a circle, the list of activities and Dismiss all](docs/media/hero.gif)

*Eyot* (pronounced "ait") is an old English word for a small island in a river.

## Features

- One shape that stays centred: a compact pill, a detached circle for a second activity that
  splits off and merges back like a drop of liquid, a card with buttons, and short HUDs for volume,
  brightness and keyboard layout.
- At rest the island can be hidden, a plain pill, a clock, or a three-part capsule with the date,
  the time and a status cluster.
- Width, height and corner radius move together on springs; content dissolves with blur and scale.
  Four animation styles, and Plasma's global animation speed is respected.
- Built-in sources for music, the on-screen display, battery, devices, network, KDE Connect and
  more; each can be switched off, and none of them polls.
- A public D-Bus API (`io.github.eyotisland.Eyot1`) and the `eyotctl` tool: progress bars,
  questions with buttons, countdowns and short heads-ups from shell, Python or any language with
  D-Bus.
- Four presets and about ninety design tokens. Colours, accent and font can follow the Plasma
  colour scheme. Presets are JSON files that you can import, export and share.
- A settings window in the style of System Settings, with a live preview.
- Placement at the top of the screen, inside a top panel, or on a panel widget that you can move
  anywhere in the panel. Primary screen, all screens or the active one.
- No cost at rest: no frames, no running animations, no polling and no child processes while
  nothing changes.
- English and Russian interface.

## In motion

The same events in the four presets (`classic`, `clean`, `glass`, `three-part`) and with the four
animation styles (`off`, `simple`, `smooth`, `expressive`):

| Presets | Animation styles |
|---|---|
| ![The four presets side by side: classic, clean, glass and three-part, each showing the music pill, the card and two activities](docs/media/presets.gif) | ![The four animation styles side by side: off, simple, smooth and expressive, playing the same events](docs/media/motion.gif) |

Inside a top panel (`placement.mode = in-top-panel`), the idle capsule with the date and the time
turns into the music pill, opens its card below the panel, shows the brightness HUD and splits off
a timer:

![Eyot inside a top Plasma panel: the date and time capsule becomes the music pill, then the brightness HUD and a tea timer](docs/media/panel.gif)

Activities with buttons: a question with *Allow* and *Block*, a timer, a download ring, the
microphone dot, an incoming call with *Decline* and *Answer*, and *Dismiss all* from the download's
card:

![Eyot showing a permission question with Allow and Block buttons, a timer, a download progress ring, the microphone privacy dot and an incoming call](docs/media/actions.gif)

Pill-only mode (`presentation.mode = pill`): the volume level, an activity's buttons and the count
of the other activities ("+2", a click shows the next one) all stay inside the pill:

![Eyot in pill-only mode: the volume level, Allow and Block buttons and a +2 counter all inside the pill](docs/media/pill-only.gif)

The clips are rendered frame by frame from the real island view at 50 frames per second and real
speed; the desktop, the panel, the track and every other piece of data are invented. The background
blur of the glass preset, which the compositor provides on a real desktop, is emulated. Lossless
APNG versions: [hero](docs/media/hero.png), [presets](docs/media/presets.png),
[motion](docs/media/motion.png), [panel](docs/media/panel.png), [actions](docs/media/actions.png),
[pill only](docs/media/pill-only.png).

## How it works

Eyot is a small host process (`eyot`) that owns a layer-shell overlay window per screen. Clients
and built-in sources describe *activities* (a song, a download, a timer); the host ranks them and
decides what the island shows.

```mermaid
flowchart LR
    subgraph clients["Your scripts and services"]
        ctl["eyotctl"]
        dbus["gdbus, Python, any D-Bus client"]
    end
    subgraph system["Plasma and system services"]
        sys["MPRIS, OSD, UPower, BlueZ,<br/>NetworkManager, PipeWire, KDE Connect"]
    end
    subgraph host["eyot (host process)"]
        api["D-Bus API<br/>checks and limits"]
        src["Built-in sources"]
        model["Activity model"]
        queue["Queue and ranking"]
        pres["Presenter"]
        view["Island view per screen"]
    end
    settings["eyot-settings"] -- "writes" --> cfg[("~/.config/eyot<br/>settings.json, presets")]
    cfg -- "watched live" --> host
    ctl --> api
    dbus --> api
    sys -- "signals only" --> src
    api --> model
    src --> model
    model --> queue --> pres --> view
```

The presenter picks one of a few views for each screen and animates between them:

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Compact: an activity starts
    Compact --> Minimal: a second activity splits off as a circle
    Minimal --> Compact: one of them ends, the circle merges back
    Compact --> Expanded: hover or click opens the card
    Minimal --> Expanded: hover or click
    Expanded --> Compact: pointer leaves
    Compact --> Idle: the last activity ends
    Idle --> HUD: volume, brightness, layout
    Compact --> HUD: volume, brightness, layout
    HUD --> Idle: after timeouts.hud
    HUD --> Compact: after timeouts.hud
```

Idle can itself be hidden, a pill, a clock or the three-part capsule. The details, including why
the host is a separate process and how the viscous split is drawn, are in
[docs/architecture.md](docs/architecture.md).

## Requirements

- KDE Plasma 6.7 or newer in a Wayland session. X11 is not supported.
- Qt 6.11 or newer (Base, Declarative, DBus), KDE Frameworks 6.30 or newer (Config,
  WindowSystem), LayerShellQt, and Kirigami for the settings window.
- To build: `qmake6`, `make` and a C++ compiler. CMake is not needed.
- Optional: libpipewire (microphone, camera and screen-capture detection), PulseAudioQt
  ("replace" mode of the volume HUD, sound output changes), libcanberra (timer sound), and `cava`
  at run time for a real spectrum in the equaliser. Missing optional parts are left out at build
  time.

`./install.sh --dry-run` checks the dependencies and names the packages to install on
Arch/Manjaro, Debian/Ubuntu, Fedora and openSUSE.

## Install and remove

```sh
git clone https://github.com/SoulOriginal/eyot.git
cd eyot
./install.sh            # build and install into ~/.local, start at login
./install.sh --help     # options: --prefix, --no-autostart, --systemd, --no-plasmoid, --dry-run
./uninstall.sh          # remove; keeps ~/.config/eyot
./uninstall.sh --purge  # also remove settings, presets and the cache
```

The installer puts `eyot`, `eyotctl` and `eyot-settings` into `~/.local/bin`, adds a D-Bus
service file (so the island starts on the first API call), launchers, the icon, an autostart
entry and, when `kpackagetool6` is present, the panel widget. If Eyot had replaced Plasma's
on-screen display, the uninstaller turns it back on.

To build by hand: `qmake6 PREFIX=~/.local && make && make install`; `make check` runs the tests.

## Quick start

```sh
eyotctl flash --icon mail-send --title "Message sent"
eyotctl show --id build --title "Building" --progress 30% --icon run-build
eyotctl update build --progress 80%
eyotctl end build --status success --dismiss-after 3
eyotctl timer 25m Tea
eyotctl run -- make -j8                      # shows progress while the command runs
eyotctl show --title "Deploy?" --action yes:Deploy --action no:Later --wait
eyotctl settings
```

`--wait` blocks until a button is pressed and prints `action yes` or `action no`, so a shell script
can ask the user a question through the island. `eyotctl state`, `list` and `watch` show what the
island is doing; `eyotctl help COMMAND` lists every option.

The same from `gdbus`, with no extra tools:

```sh
gdbus call --session --dest io.github.eyotisland.Eyot \
    --object-path /io/github/eyotisland/Eyot \
    --method io.github.eyotisland.Eyot1.Flash \
    "{'icon': <'network-wireless'>, 'title': <'Connected'>, 'duration': <2.0>}"
```

The API reference is in [docs/api.md](docs/api.md); [examples/](examples/) has shell, `gdbus` and
Python scripts for heads-ups, progress and questions.

## Customisation

Open the settings with `eyotctl settings`, `eyot --settings`, the *Eyot Settings* launcher or
*Settings…* in the island's right-click menu. The pages are Appearance, Content, Sources,
Animation, Behaviour, Presets and About, and every change shows up live. Everything is also in two
plain files: `~/.config/eyot/settings.json` and `~/.config/eyot/presets/*.json`.

### Presets

| Preset | Look |
|---|---|
| `three-part` (default) | A capsule with the date on the left, the time at the exact centre and a status cluster on the right; colours, accent and font from the Plasma colour scheme. |
| `classic` | An opaque black pill with white text, hidden when idle. |
| `glass` | Translucent glass with background blur, a gradient edge and a teal accent. |
| `clean` | A plain black 28 px capsule with as few elements as possible; fits a top panel. |

### Design tokens

A preset is a set of tokens. You can duplicate a built-in preset in the settings window and change
any of them, or write a small JSON file that inherits from another preset:

```json
{
  "schemaVersion": 1,
  "id": "warm-glass",
  "name": "Warm glass",
  "extends": "glass",
  "tokens": {
    "color": { "accent": "#ffffb86c" },
    "expanded": { "radius": 32, "width": 440 },
    "shadow": { "color": "none", "blur": 0 }
  }
}
```

| Group | What it controls |
|---|---|
| `shape.*` | Height, corner radius (a pill or a rounded rectangle), margin from the top, padding, attached to the screen edge or floating |
| `compact.*` | One activity: what sits in the middle (nothing, a gap, the clock), maximum width, subtitle |
| `minimal.*` | Size and gap of the detached circle |
| `expanded.*` | The card: width, height limits, radius, padding |
| `hud.*`, `ring.*` | HUD width and bar height, progress ring thickness |
| `idle.*` | The island at rest: hidden, pill, clock or three-part capsule |
| `color.*` | Background, text, accent, positive, negative and warning colours, privacy dot colours |
| `edge.*`, `blur.*`, `shadow.*` | Edge width and gradient, top highlight, background blur, drop shadow |
| `font.*` | Family, sizes, weight, tabular digits |
| `threePart.*` | Which part shows the date, the time or the status, date and time formats, language of dates, alignment |
| `media.*` | Cover art size and radius, equaliser bars |
| `motion.*` | Spring profiles (duration and bounce) and which shape changes use them |

Colours and the font can be `auto`: they are then read from the Plasma colour scheme and follow it
when you switch schemes or the accent colour. The full list and more examples are in
[docs/theming.md](docs/theming.md).

### Animation styles

`appearance.animationStyle` works with every preset:

| Style | What runs |
|---|---|
| `expressive` (default) | Springs with bounce, dissolve with blur and scale, viscous split and merge, hover and press cues. |
| `smooth` | Springs without bounce, dissolve with opacity only, the circle slides out. |
| `simple` | One plain curve for every shape change, cross-fades, no shaders. |
| `off` | Every change is instant. |

Plasma's animation speed scales every style, and speed 0 makes everything instant. Reduced motion
and overshoot have their own switches.

### Pill-only mode

`presentation.mode = pill` (Settings → Behaviour → Island) keeps everything inside the pill. No card
opens; volume and brightness show as a level in the pill; short messages replace its content for a
moment; the other activities become a count ("+2") that shows the next one on a click; and an
activity that asks for an answer gets its buttons inside the pill. Every action is also in the
right-click menu. The default is `full`.

### Placement and screens

- Top of the screen (default): below the panels, centred.
- In a top panel (`placement.mode = in-top-panel`): the pill fits the panel's thickness and sits in
  the middle of the panel, in place of its clock.
- On the panel widget: add the *Eyot Island* widget to a top panel. The island sits wherever the
  widget is and moves with it; remove the widget and the island returns to its configured place.
  A clock widget can also be the anchor and keep its own popup. The widget's menu can hide, show
  and restart the island.
- `screens.mode`: the primary screen, every screen, or the screen the compositor treats as active.

### Behaviour

| Setting | Default | What it does |
|---|---|---|
| `mouse.hoverExpands`, `mouse.hoverDelay` | on, 400 ms | Open the card when the pointer rests on the island |
| `mouse.clickOpensCard` | on | A click opens the card unless the activity has its own action |
| `mouse.wheel` | `kind` | Wheel changes the player volume or timer minutes, switches activities, or does nothing |
| `queue.maxCircles` | 1 | One or two detached circles next to the pill |
| `queue.keepMediaVisible` | on | Playing music keeps its circle even when other activities outrank it |
| `timeouts.hud`, `.flash`, `.alert` | 1.5 s, 2.5 s, 4 s | How long HUDs, heads-ups and alerts stay |
| `fullscreen.showOver` | critical, calls, finished timers | What may appear over a fullscreen window |
| `privacy.dots` | on | Coloured dots while the microphone, camera or screen capture is in use |
| `privacy.hidePrivateWhileSharing` | on | Hide private content while the screen is being shared |
| `priorities.kindOrder`, `priorities.sources` | built-in order | Which kinds of activity and which sources win when several compete |
| `api.enabled` | on | Accept content from other programs |

Each built-in source has its own options as well: battery thresholds, quick timer lengths, whether
to fetch remote cover art, the OSD mode, which network events to show, low-battery levels for
Bluetooth devices and phones, and so on.

## Built-in sources

Each one can be turned off, and none of them polls: they react to D-Bus signals and kernel events.

| Source | Shows |
|---|---|
| Media (MPRIS) | Cover, title and an equaliser while playing; a card with a seek bar and controls; the wheel changes the player volume. |
| On-screen display | Volume, mute, microphone, brightness, keyboard brightness, keyboard layout and power profile HUDs, next to Plasma's pop-ups or instead of them. |
| Do Not Disturb, battery | Short notices; a low battery stays until you plug in. |
| Job progress | Progress that applications report to the task manager, such as file copies in Dolphin. |
| Privacy | Microphone, camera and screen capture in use, as coloured dots and an activity. |
| Timer | `eyotctl timer`, quick timers in the idle card, +1 min, pause, optional sound. |
| Devices | Bluetooth devices and their battery, sound output, displays, removable drives with *Eject*. |
| Network | Wi-Fi, cable, VPN, airplane mode, no internet. |
| KDE Connect | Calls with *Mute*, phone battery, received files, *Find my phone*. |
| Night Light, Plasma Vault | Colour temperature changes; vaults opened and closed. |
| Notification mirror (off by default) | Plasma notifications as expandable pop-ups, without touching Plasma's own. |
| System health (off by default) | Low disk space and overheating. |

To add content of your own, use the API from any language or write a built-in source:
[docs/sources.md](docs/sources.md#add-your-own-source).

## Performance at rest

An indicator is on screen all day, so Eyot is built to cost nothing while nothing changes. At rest
it draws no frames, runs no animations and starts no processes; the only timer is the clock,
re-armed once a minute when a clock is shown. On a Plasma 6.7 Wayland session it draws 0 to 2
frames per minute and uses less than 0.01 % CPU while idle. The measurement suite is in
`tests/perf/`, and [docs/architecture.md](docs/architecture.md#tests-and-performance) describes the
budget and how to run it.

## Screenshots

Static screenshots from a Plasma 6.7 session; the track and all other data are invented.

| Preset | Idle | Music (compact) | Card |
|---|---|---|---|
| Three parts (default) | ![Three-part preset at rest: date, time and status](docs/screenshots/three-part-idle.png) | ![Three-part preset with a music pill](docs/screenshots/three-part-compact.png) | ![Three-part preset with the music card](docs/screenshots/three-part-expanded.png) |
| Classic | *(hidden)* | ![Classic preset with a music pill](docs/screenshots/classic-compact.png) | ![Classic preset with the music card](docs/screenshots/classic-expanded.png) |
| Glass | ![Glass preset at rest](docs/screenshots/glass-idle.png) | ![Glass preset with a music pill](docs/screenshots/glass-compact.png) | ![Glass preset with the music card](docs/screenshots/glass-expanded.png) |
| Clean | ![Clean preset at rest](docs/screenshots/clean-idle.png) | ![Clean preset with a music pill](docs/screenshots/clean-compact.png) | ![Clean preset with the music card](docs/screenshots/clean-expanded.png) |

Two activities and the volume HUD: [three-part](docs/screenshots/three-part-minimal.png),
[classic](docs/screenshots/classic-minimal.png), [glass](docs/screenshots/glass-minimal.png),
[clean](docs/screenshots/clean-minimal.png); HUD only:
[three-part](docs/screenshots/three-part-hud.png), [classic](docs/screenshots/classic-hud.png),
[glass](docs/screenshots/glass-hud.png), [clean](docs/screenshots/clean-hud.png).

## FAQ

### Does it work on X11 or GNOME?

No. Eyot needs Plasma 6 on Wayland: it uses the layer-shell protocol through LayerShellQt and
Plasma's own services for the OSD, the colour scheme and the panels.

### Does it replace Plasma's volume and brightness pop-ups?

Only if you ask it to. By default (`sources.osd.mode = mirror`) the island shows its HUD next to
Plasma's pop-ups; `replace` turns Plasma's off, and the uninstaller turns them back on.

### Does it need root?

No. It builds and installs into `~/.local` and starts from your autostart, from D-Bus activation on
the first API call, or from an optional systemd user unit.

### Can I show my own progress or questions?

Yes, with `eyotctl` or a D-Bus call from any language; see [Quick start](#quick-start) and
[docs/api.md](docs/api.md).

## Documentation

- [docs/architecture.md](docs/architecture.md): processes, modules, event flow, tests.
- [docs/api.md](docs/api.md): the D-Bus API and `eyotctl`.
- [docs/sources.md](docs/sources.md): built-in sources and adding your own.
- [docs/theming.md](docs/theming.md): tokens, presets and themes.
- [docs/translations.md](docs/translations.md): translations and adding a language.
- [CHANGELOG.md](CHANGELOG.md).

## Licence

Code: GPL-3.0-or-later. The D-Bus interface description and the examples: MIT. Presets: CC0-1.0.
Documentation, screenshots and clips: CC-BY-SA-4.0. The licence texts are in
[LICENSES/](LICENSES/); every file names its licence in an SPDX header or a `.license` file next to
it.
