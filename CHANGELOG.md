<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Changelog

All notable changes to Eyot are recorded in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). The D-Bus interface has its own
version (`io.github.eyotisland.Eyot1`, see [docs/api.md](docs/api.md#3-versioning)).

## 0.1.0 - 2026-12-01

First public release.

### Added

- Host `eyot`: a C++/Qt 6 process that draws the island in an overlay layer-shell window on
  Plasma's Wayland session, always horizontally centred, with an input mask so that clicks beside
  the shapes pass through and a shaped background blur for translucent presets.
- Views: idle (hidden, pill, clock or three-part capsule), compact, minimal with one or two
  detached circles, expanded card (hover peek, click to pin, automatic alert), HUD, an idle card
  with quick timers, and a context menu drawn inside the island. "Dismiss all" is available in the
  card and the context menu; critical and sticky activities close only after a confirmation.
- Pill-only mode (`presentation.mode = pill`, Settings → Behaviour → Island): nothing opens beside
  the pill. Volume and brightness show as a level inside it, short messages replace its content for
  a moment, other activities are a count ("+N") that shows the next one, an alert puts its activity
  into the pill, and an activity that asks for an answer gets its buttons inside the pill. Every
  action is also in the context menu (with *Next activity*). `GetCapabilities` lists the feature
  `pill-only` while it is on. The default is `full`.
- Animation: spring profiles fitted to Bézier curves with retargeting; width, height and radius
  move together; content dissolves with blur and scale; the leading icon moves between compact and
  card; viscous split and merge with a precompiled shader; hover and press cues. Plasma's
  animation speed is followed; four styles (`off`, `simple`, `smooth`, `expressive`).
- Shared clock: between the resting capsule and a compact pill with the clock in its middle, the
  time moves as one element instead of dissolving.
- Activity model and importance queue: ongoing activities and transients, priorities `critical` to
  `low`, merge keys, eviction, stale data, sticky and private activities, user choice of the
  primary activity, pause for an hour, Do Not Disturb and fullscreen rules.
- D-Bus API v1 `io.github.eyotisland.Eyot1`: `Show`, `Update`, `End`, `Flash`, `List`, `GetState`,
  `GetCapabilities`; signals `ActionInvoked`, `ActivityClosed`, `StateChanged`; owner tokens,
  targeted signals, size and rate limits, text and image sanitising. Interface description in
  `dbus/` (MIT).
- `eyotctl`: `show`, `update`, `end`, `flash`, `list`, `state`, `caps`, `watch`, `timer`, `run`,
  `settings`, `version`, with typed values, stored owner tokens and `--wait`.
- Built-in sources, each one switchable and event-driven: media (MPRIS, cover art, controls, seek,
  wheel volume, equaliser, optional spectrum), clock and date, volume, brightness, layout and
  power-profile HUDs (mirror or replace Plasma's pop-ups, with the previous setting restored), Do
  Not Disturb, battery and charging, job progress, microphone, camera and screen capture
  indicators, timer with optional sound, Bluetooth devices, sound output, displays, removable
  drives with eject, NetworkManager (Wi-Fi, cable, VPN, airplane mode, connectivity), KDE Connect,
  Night Light, Plasma Vault; notification mirror and system health (both off by default). A
  pop-up duration setting covers sources that only show pop-ups.
- Presets `three-part` (default, colours from the Plasma scheme), `classic`, `glass` and `clean`;
  about ninety design tokens; `auto` colours and font from the Plasma theme, followed live; JSON
  preset files with inheritance, import and export (CC0 for the shipped presets).
- Three-part capsule options: `threePart.align` (with `center`, the time stays on the island's
  centre and the capsule moves to the side) and `threePart.locale` (the language of the island's
  dates and times, independent of the system's time format; empty keeps the system's).
- Placement: top of the screen, inside a top panel with the panel's thickness read from the shell,
  or anchored to the *Eyot Island* panel widget; primary, all or active screen.
- Settings window `eyot-settings` (Kirigami): Appearance, Content, Sources, Animation, Behaviour,
  Presets and About pages with a live preview; settings applied live.
- Panel widget with *Island Settings…*, *Hide/Show the Island* and *Restart the Island*, and the
  `io.github.eyotisland.Eyot1.Panel` interface it uses. The anchor key `clickThrough` (API
  revision 2, feature `panel-click-through`) lets a widget beneath, such as a panel clock, take the
  clicks on the resting island and on the clock of a compact pill, so the clock keeps its own popup
  while the island draws its capsule.
- Russian translation of the island, the settings window and the panel widget.
- Per-user installation without root: `install.sh` and `uninstall.sh`, D-Bus activation, autostart
  entry or optional systemd user unit, install manifest, dependency check with package names for
  common distributions.
- Tests: logic and view rules headless (`qmltestrunner`), the API against the real host on a
  private bus, C++ unit tests, and a performance suite (idle frames, wake-ups, transition cost).
- Documentation: README (English and Russian), architecture, API, sources, theming and
  translations guides, examples in shell and Python, screenshots and a short animation.
