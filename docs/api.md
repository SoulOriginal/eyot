<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Eyot D-Bus API, version 1

Eyot exposes one public interface on the session bus. Any program or script can use it to put its
own content into the island: an ongoing activity that stays until it is ended (a build, a call,
a download, a timer) or a short transient flash that disappears by itself (a heads-up such as
"Copied" or a volume level). The built-in sources go through the same activity store, so external
clients get the same features.

The contract is the interface description
[`dbus/io.github.eyotisland.Eyot1.xml`](../dbus/io.github.eyotisland.Eyot1.xml) (MIT licence, so
you can copy it into any project and generate bindings from it). This document is the reference
for client authors.

## Contents

1. [Where to find it](#1-where-to-find-it)
2. [Concepts](#2-concepts)
3. [Versioning](#3-versioning)
4. [Methods](#4-methods)
5. [Signals](#5-signals)
6. [Properties](#6-properties)
7. [The activity dictionary](#7-the-activity-dictionary)
8. [Transients](#8-transients)
9. [Errors](#9-errors)
10. [Limits and rate limiting](#10-limits-and-rate-limiting)
11. [Content rules and security](#11-content-rules-and-security)
12. [Examples with gdbus](#12-examples-with-gdbus)
13. [Example in Python](#13-example-in-python)
14. [eyotctl](#14-eyotctl)
15. [Notes for client authors](#15-notes-for-client-authors)
16. [Panel interface](#16-panel-interface)

## 1. Where to find it

| What | Value |
|---|---|
| Bus | session bus |
| Bus name | `io.github.eyotisland.Eyot` |
| Object path | `/io/github/eyotisland/Eyot` |
| Interface | `io.github.eyotisland.Eyot1` |
| Error names | `io.github.eyotisland.Eyot1.Error.<Name>` |
| Description file | `dbus/io.github.eyotisland.Eyot1.xml` |
| Command-line client | `eyotctl` |

The object also implements the standard `org.freedesktop.DBus.Properties`,
`org.freedesktop.DBus.Introspectable` and `org.freedesktop.DBus.Peer` interfaces.

Activation. A normal installation puts a D-Bus service file into
`~/.local/share/dbus-1/services/`, so the bus starts the island on the first call if it is not
running. If Eyot is not installed, calls fail with
`org.freedesktop.DBus.Error.ServiceUnknown`; a well-behaved client then simply carries on without
the island.

Single instance. The host owns the bus name without queueing; a second `eyot` process exits.
Activities are not persisted: when the host exits they are gone, and clients see the name owner
change.

Summary of the interface:

```text
Show(in  s id, in  a{sv} activity, out s id)
Update(in s id, in a{sv} changes)
End(in s id, in a{sv} options)
Flash(in a{sv} hud, out s id)
List(out aa{sv} activities)
GetState(out a{sv} state)
GetCapabilities(out a{sv} caps)

signal ActionInvoked(s id, s action)          targeted (unicast)
signal ActivityClosed(s id, s reason)         targeted (unicast)
signal StateChanged(a{sv} state)              broadcast

property u Version           read, constant
property s View              read, emits PropertiesChanged
property s PrimaryActivity   read, emits PropertiesChanged
property u ActivityCount     read, emits PropertiesChanged
property b Paused            read, emits PropertiesChanged
```

## 2. Concepts

### Activities and transients

- An ongoing activity is created with `Show`. It stays until its owner ends it, the user
  dismisses it, or one of its lifetimes expires. Ongoing activities compete for the visible
  places: the primary pill and one or two detached circles. The rest are kept and counted
  in the card ("+N more").
- A transient is created with `Flash`. It is shown in the main pill for a short time and
  leaves by itself; meanwhile the primary activity moves into the circle and comes back
  afterwards. Built-in volume, brightness and layout HUDs are transients too.

The order of ongoing activities is their rank, compared in this order:

1. `priority`: critical > high > normal > low;
2. `relevance`: higher first;
3. the kind's rank: call > recording = privacy > timer > navigation > progress > media >
   notification > status > generic (users can reorder kinds in the settings);
4. age: the older ongoing activity wins, so a newcomer of equal rank never takes the pill
   from what the user is already watching. Among transients the newer one wins.

A user choice (clicking a circle, swapping, cycling with the wheel) makes an activity the chosen
primary; it then stays in the pill until it is removed or the user chooses another one, unless a
`critical` activity arrives. Updates never reorder the island by themselves; only rank changes,
expiries and user actions do.

### Ids

- An id has 1 to 64 characters of `[A-Za-z0-9._:-]`.
- The id namespace is shared by all clients. Use a prefix of your own, for example
  `org.example.backup` or `myscript.build`.
- Ids starting with `eyot.` belong to the built-in sources. Clients cannot create, update or end
  them.
- An empty id in `Show` makes the host generate one of the form `a-<n>`.
- Activity ids are visible to every client (through `GetState` and `PrimaryActivity`); activity
  content is not. Do not put anything secret into an id.
- After `ActivityClosed` the id is free again.

### Owner, token and signal delivery

- An activity is owned by the connection (unique bus name, such as `:1.42`) that created it.
- `Update`, `End` and a replacing `Show` are accepted from the owner, or from any connection whose
  call carries the activity's owner token: a secret chosen by the client and set with the
  `token` key when the activity is created. The host never returns or logs it. Without a token,
  only the creating connection can change the activity.
- Command-line tools need a token: every `gdbus` or `eyotctl` call is a separate process with a new
  connection. `eyotctl` always sets one (section 14).
- `ActionInvoked` and `ActivityClosed` are targeted signals, never broadcast. They go to the
  owner and to every connection that has proved the token in an accepted call, for as long as that
  connection stays on the bus.
- An `Update` whose dictionary contains nothing but `token` changes nothing. It is the explicit
  claim: it checks that the activity exists and that the token is right, and from then on the
  caller receives the activity's signals and sees it in `List`. This is how a second process (for
  example `eyotctl watch ID`) follows an activity created by another one.

The token protects clients from each other's mistakes, not from attacks: any process of the same
user can read the bus traffic and the files in which tokens are stored.

### States and lifetimes

```text
Show ─► active ⇄ stale ─(End)─► ended ─(dismiss window over)─► removed ─► ActivityClosed
          │        │
          └────────┴─(timeout, ttl, dismissed, evicted, disconnected, rejected)─► removed
```

- active: the normal state.
- stale: no `Show` or `Update` for `staleAfter` seconds; the island shows it dimmed. The next
  `Show` or `Update` makes it active again.
- ended: after `End` with a dismiss window (`dismissAfter`, or else `dismissAfterEnd`). The
  final content stays on screen with the status glyph. `Update` is no longer accepted. `Show` with
  the same id closes the ended one (reason `replaced`) and starts a new activity with that id.
- removed: gone. The receivers of the activity's signals get `ActivityClosed` exactly once.

Every deadline (timeout, stale, dismiss window, lifetime, end of a transient) is driven by a single
timer armed to the nearest one, so lifetimes cost nothing while nothing changes.

## 3. Versioning

- Major version in the interface name. `Eyot1` is version 1. Its method signatures and the
  meaning of existing keys never change once released.
- Additive revisions within `Eyot1`. New optional keys, kinds, content types, close reasons,
  capability entries, methods, signals and properties may be added. Each such revision
  increments the `Version` property and `apiVersion` in `GetCapabilities`, and is listed in the
  table below.
- Clients must be tolerant. Ignore unknown keys in dictionaries you receive; treat an unknown
  close reason as `ended` and an unknown view as `idle`. The host ignores unknown keys it receives
  (and reports them in its debug log), so a newer client works with an older host.
- Detect features, not versions. Before using something newer than revision 1, check
  `kinds`, `contentTypes` and `features` in `GetCapabilities`. A method that an older host lacks
  fails with `org.freedesktop.DBus.Error.UnknownMethod`.
- Version 2. An incompatible change adds a new interface `io.github.eyotisland.Eyot2`,
  described in `dbus/io.github.eyotisland.Eyot2.xml`, with errors under
  `io.github.eyotisland.Eyot2.Error.`. It is exported on the same bus name and object path next to
  `Eyot1`. `Eyot1` stays available, implemented over the same core, for at least one major release
  after that, and its removal is announced in the changelog. A client picks the highest interface
  it knows by introspecting the object.
- Debug interface. `io.github.eyotisland.Eyot1.Debug` exists only when the host runs with
  `EYOT_DEBUG=1` (performance counters). It is not part of the API and may change at
  any time.

| Revision | Eyot release | Changes |
|---|---|---|
| 1 | 0.1.0 | Initial interface. |
| 2 | next release | Panel interface: the anchor key `clickThrough`; feature `panel-click-through`. Feature `pill-only`; no method or signal changed. |

## 4. Methods

The host handles calls asynchronously and answers at once; nothing waits for an animation, and
the host never blocks on a client. Validation happens before any change: a rejected call changes
nothing.

### Show

```text
Show(in s id, in a{sv} activity, out s id)
```

Creates an ongoing activity, or fully replaces an existing one (an upsert). Keys that are not
given take their defaults, so calling `Show` again with the same arguments is harmless; scripts can
safely run twice.

- `id`: the activity id, or `""` to let the host generate one.
- `activity`: the dictionary of section 7.
- Returns the id of the activity: the given one, a generated one, or, when `mergeKey` matched, the
  id of the existing activity.

Rules:

- New id: creates the activity; the caller becomes its owner.
- Existing id of the caller (or with the right token): replaces the content completely; absent
  keys return to their defaults. `created` (and so the age used for ranking and the `ttl`) is kept,
  and no `ActivityClosed` is sent. The token stays as set at creation; a `token` key in a
  replacing `Show` only serves as proof.
- Existing id of another owner without the right token: `NotOwner`.
- Ended activity with this id: the ended one is closed with `replaced` and a new activity
  starts with the same id.
- `mergeKey` matching an activity of the same owner: that activity is replaced in place
  (as `Show` on its id) and its id is returned, whatever `id` was passed.
- Kind `hud` is not accepted (`InvalidArgument`); use `Flash`.

Errors: `InvalidArgument`, `NotOwner`, `PayloadTooLarge`, `RateLimited`, `LimitReached`,
`Disabled`.

### Update

```text
Update(in s id, in a{sv} changes)
```

Merges the given keys into an ongoing activity that has not ended, or into one of the caller's
transients (where it acts like a merge, section 8). Keys that are not given keep their values.

- A key given with its empty value returns to its default: `""` for strings, `-1` for
  `progress`, `0` for `countdown` and `countup`, an empty dictionary for slots and `expanded`, an
  empty array for `actions`.
- An update that changes only text or values within the same size class is drawn in place,
  without a shape animation or a dissolve. Several updates within one frame are coalesced.
- An accepted update (other than a token-only claim) makes a stale activity active again and
  restarts `timeout` and `staleAfter`. It never extends `ttl`.
- `alert: true` requests the brief automatic expansion (section 7, `alert`).
- An update carrying only `token` is the claim of section 2 and changes nothing else.

Errors: `InvalidArgument`, `UnknownActivity` (also when the activity has already ended),
`NotOwner`, `PayloadTooLarge`, `RateLimited`.

### End

```text
End(in s id, in a{sv} options)
```

Finishes an activity. All options are optional:

| Key | Type | Meaning |
|---|---|---|
| `status` | s | `success`, `error`, `cancelled` or `""` (default). The status glyph shown during the dismiss window: a check in the positive colour, a cross in the negative colour, a dash in the dimmed colour, or none. |
| `dismissAfter` | d | Length of the dismiss window in seconds, 0 to 3600. Overrides the activity's `dismissAfterEnd`. 0 removes the activity at once. |
| `final` | a{sv} | Last display changes, the same keys as `Update`, applied before ending. |
| `token` | s | The owner token, when the caller is not the owner. |

- Ending an activity that has already ended succeeds and changes nothing.
- `End` on a waiting or shown transient ends it early.
- `ActivityClosed(id, "ended")` is sent when the activity actually leaves the island, that is at
  the end of the dismiss window (a user dismissal during the window also counts as `ended`).

Errors: `InvalidArgument`, `UnknownActivity` (no activity with this id), `NotOwner`,
`PayloadTooLarge`, `RateLimited`.

### Flash

```text
Flash(in a{sv} hud, out s id)
```

Shows a transient. It takes the activity keys plus `duration` and leaves by itself; merging,
waiting and the ignored keys are described in section 8. Returns the id of the transient: a new
one, or the id of the transient it merged into via `mergeKey`. The id can be used with `Update` and
`End` while the transient is waiting or shown, by the same connection.

Errors: `InvalidArgument`, `PayloadTooLarge`, `RateLimited`, `LimitReached`, `Disabled`.

### List

```text
List(out aa{sv} activities)
```

Returns the caller's own activities and transients: those it created and those it has claimed
with the token, in rank order. Each entry is the normalised dictionary (after defaults,
clamping, truncation and sanitising) plus these read-only keys:

| Key | Type | Meaning |
|---|---|---|
| `id` | s | The activity id. |
| `state` | s | `active`, `stale` or `ended`. Accept other values too. |
| `created` | x | Creation time, Unix milliseconds. |
| `updated` | x | Time of the last accepted `Show` or `Update`, Unix milliseconds. |

The token is never returned. `alert` is an event flag of a single call, not stored, so it is not
returned either.

Errors: `RateLimited`.

### GetState

```text
GetState(out a{sv} state)
```

Returns what the island shows right now on the primary screen (or, in "follow the active screen"
mode, on the screen that shows the island). The same dictionary is broadcast by `StateChanged`.

| Key | Type | Meaning |
|---|---|---|
| `view` | s | `idle`, `compact`, `minimal`, `expanded`, `hud` or `hidden` (below). |
| `primary` | s | Id of the primary ongoing activity, also while a transient covers it; `""` if there is none. |
| `secondary` | as | Ids shown as detached circles (0 to 2 entries, in order). |
| `expanded` | b | A card is open: a peek (opened by hovering), a pinned card (opened by a click) or an alert. |
| `pinned` | b | The open card was opened by a click and stays until the user closes it. |
| `paused` | b | The user has hidden the island for a while ("Hide for 1 hour"). |
| `count` | u | Number of ongoing activities the island holds, including those that are not visible and ended ones in their dismiss window. Transients are not counted. |

| View | When |
|---|---|
| `idle` | Nothing to show. Depending on the preset the island is an empty pill, a clock, the three-part capsule, or not drawn at all. |
| `compact` | A primary activity and no secondary. |
| `minimal` | A primary and at least one secondary: the pill plus detached circles. |
| `expanded` | A card is open. |
| `hud` | A transient occupies the main pill. |
| `hidden` | Nothing is drawn because the island is paused or a fullscreen window allows nothing over it. |

The view is derived in that order of precedence: `hidden`, then `expanded`, then `hud`, then `minimal`,
then `compact`, else `idle`. Treat unknown views as `idle`.

### GetCapabilities

```text
GetCapabilities(out a{sv} caps)
```

| Key | Type | Meaning |
|---|---|---|
| `apiVersion` | u | Revision of `Eyot1`, the same as the `Version` property; 2 for now (section 3). |
| `maxPayloadBytes` | u | 16384. |
| `maxActions` | u | 3. |
| `kinds` | as | Accepted activity kinds. |
| `contentTypes` | as | Accepted content slot types. |
| `features` | as | Optional features available right now, a subset of: `spectrum` (real audio spectrum for the media source), `pipewire` (built with PipeWire: microphone, camera and screen-capture indicators), `blur` (the compositor blurs behind the island), `pulseaudio` (built with PulseAudioQt: volume HUDs in replace mode), `kconfig` (built with KF6 Config: Plasma's colours, replacing Plasma's pop-ups), `canberra` (built with libcanberra: the timer's sound), `panel` (the panel widget's interface, section 16), `panel-click-through` (the anchor key `clickThrough`, section 16), `pill-only` (the user keeps everything inside the pill: no card opens, see below "Pill-only mode"). Ignore names you do not know. |

Clients must ignore unknown keys and values. `GetCapabilities` is also the cheapest way to check
that the island is there.

## 5. Signals

### ActionInvoked

```text
ActionInvoked(s id, s action)
```

The user pressed one of the activity's buttons (`action` is the button's `id`), or clicked the
body of the activity, in the pill or in the card, while `defaultAction` is set (`action` is the
`defaultAction` value). Without `defaultAction` a click opens or closes the card and nothing is
sent.

- Targeted to the owner and the token holders of section 2; other clients never see it.
- The island does nothing else on the client's behalf. In particular it never runs commands; the
  client reacts to the signal itself and updates the activity (for example a toggle's `toggled`).
- If no receiver is connected any more, the action is lost. Use `bound` if your activity makes no
  sense without your process.

### ActivityClosed

```text
ActivityClosed(s id, s reason)
```

The activity or transient has left the island for good. Sent once, targeted like
`ActionInvoked`.

| Reason | When |
|---|---|
| `ended` | The owner called `End`; sent when the dismiss window is over. |
| `dismissed` | The user dismissed it (context menu "Dismiss", or a click on a transient). |
| `expired` | `timeout` or `ttl` ran out; a host-managed timer finished (sent when its dismiss window is over); a transient's duration ended; a transient waited more than 10 s, or was interrupted by a critical activity with less than 0.5 s left. |
| `evicted` | Removed to make room: the island already held 32 ongoing activities, or 16 transients were waiting. |
| `disconnected` | A `bound` activity whose owner left the bus. |
| `replaced` | An ended activity was shown again with the same id, or a newer transient of the same kind took the transient's place. |
| `rejected` | Accepted first, then refused: a transient arrived while the island was paused, or the user turned off activities from API clients. |

Clients must treat unknown reasons like `ended`.

### StateChanged

```text
StateChanged(a{sv} state)
```

Broadcast whenever a value of the `GetState` dictionary changes. Changes within one event loop pass
are coalesced into one emission, and the full state is sent, not a delta. It describes the island,
not anyone's content: only views and ids. The properties of section 6 change at the same time and
emit `org.freedesktop.DBus.Properties.PropertiesChanged`.

## 6. Properties

All properties are read-only.

| Property | Type | Changes | Meaning |
|---|---|---|---|
| `Version` | u | constant | Revision of `Eyot1` implemented by the host, starting at 1. |
| `View` | s | `PropertiesChanged` | Same as `view` in `GetState`. |
| `PrimaryActivity` | s | `PropertiesChanged` | Same as `primary`. |
| `ActivityCount` | u | `PropertiesChanged` | Same as `count`. |
| `Paused` | b | `PropertiesChanged` | Same as `paused`. While paused only `critical` ongoing activities are shown, new transients are dropped (`rejected`) and alerts other than critical ones are suppressed. Calls still succeed. The pause ends after one hour or when the user resumes it. |

## 7. The activity dictionary

`Show`, `Update`, `Flash` and the `final` option of `End` take an `a{sv}` with the keys below. All
keys are optional.

### Value types

The table gives the canonical D-Bus type of each key. Numeric keys (`d` and `x`) accept any D-Bus
numeric type (`y n q i u x t d`) and convert it, so shell and scripting clients are not tripped up
by integer versus floating-point literals. Strings are never converted to numbers, and booleans
are never converted from numbers. Any other type, a non-finite number or a negative duration
fails with `InvalidArgument`. Unknown keys are ignored.

### Keys

| Key | Type | Default | Values and limits | Meaning |
|---|---|---|---|---|
| `kind` | s | `generic` | see [kinds](#kinds) | What the activity is about; sets its rank among equals and some behaviour. Unknown kinds become `generic`. `hud` only through `Flash`. |
| `priority` | s | `normal` | `critical`, `high`, `normal`, `low` | Importance level. Other values fail. |
| `relevance` | d | 0 | finite, clamped to ±1e6 | Tie-break inside one priority level, higher first. |
| `title` | s | `""` | ≤ 120 | Main text. |
| `subtitle` | s | `""` | ≤ 240 | Second line. Hidden in the compact view when `private`. |
| `body` | s | `""` | ≤ 1000, line breaks kept | Longer text, shown only in the expanded card. |
| `icon` | s | the kind's glyph | theme icon name `[A-Za-z0-9._-]{1,128}`, or an absolute file path | Shown when there is no `image`. |
| `image` | s | none | absolute path to a PNG, JPEG or SVG file, ≤ 4 MiB | For example cover art. No URLs. |
| `progress` | d | `-1` | 0 to 1, clamped; `-1` means none | Fraction done. |
| `indeterminate` | b | false | | Work of unknown size; drawn as a spinner while visible. |
| `accent` | s | `auto` | `#rrggbb`, `#aarrggbb`, `auto` | Colour of rings, bars, keylines and highlights. `auto` is the preset's accent. |
| `countdown` | x | none | target time, Unix ms | The island shows the time left. Not together with `countup` (`InvalidArgument`). |
| `countup` | x | none | start time, Unix ms | The island shows the time elapsed. |
| `leading` | a{sv} | derived | [slot](#content-slots) | Left part of the compact pill. |
| `trailing` | a{sv} | derived | slot | Right part of the compact pill. |
| `minimal` | a{sv} | derived | slot | Content of the detached circle. |
| `expanded` | a{sv} | derived | [layout and regions](#expanded-card) | The expanded card. |
| `actions` | aa{sv} | none | ≤ 3 [actions](#actions) | Buttons of the card. More than 3 fail. |
| `defaultAction` | s | `""` | action id syntax | Sent with `ActionInvoked` on a body click. `""` means the click opens the card. Need not be one of the buttons. |
| `timeout` | d | 0 | seconds, 0 = none, ≤ `ttl` | Inactivity lease: expires (`expired`) `timeout` seconds after the last `Show` or `Update`. Not for sticky or ended activities. |
| `staleAfter` | d | 0 | seconds, 0 = never | Becomes stale this long after the last `Show` or `Update`. |
| `dismissAfterEnd` | d | 0 | 0 to 3600 s | Length of the dismiss window after `End`, unless `End` passes `dismissAfter`. 0 = leave at once. |
| `ttl` | d | 28800 | 1 to 28800 s | Hard maximum lifetime since creation (8 h), for every activity. |
| `bound` | b | false | | Remove (`disconnected`) when the owner leaves the bus. `eyotctl` never sets it. |
| `mergeKey` | s | `""` | ≤ 64, id syntax | Same key from the same owner updates the existing activity in place (see `Show`). |
| `sticky` | b | false | | Exempt from `timeout` and from eviction. Still ended by its owner or the user, and `ttl` still applies. |
| `alert` | b | false | | Event flag of this call, not stored: the card opens on its own for 4 s (not pinned), then collapses. At most once per activity per 10 s; suppressed by Do Not Disturb and while paused unless `critical`; dropped while another card is open unless `critical` (then shown as a banner in that card). |
| `private` | b | false | | The compact view shows title-level text only. While the screen is shared or recorded, the card also shows only the title (a user setting, on by default). |
| `token` | s | `""` | 16 to 128 printable ASCII characters | Owner token (section 2). Write-only; set when the activity is created. Use random characters. |
| `created`, `updated` | x | set by the host | Unix ms | Read-only; ignored on input. |
| `state` | s | set by the host | `active`, `stale`, `ended` | Read-only; present in `List` output. |

Text. Strings are UTF-8. Length limits are counted in Unicode code points after sanitising
(section 11). Longer text is truncated at a grapheme boundary and ends with "…". Identifiers
(`id`, action ids, `defaultAction`, `mergeKey`, `token`) are never truncated: if they break their
rules the call fails with `InvalidArgument`.

### Kinds

| Kind | Rank | Typical use and special behaviour |
|---|---|---|
| `call` | 8 (first) | Voice or video call. Shown over fullscreen windows by default. |
| `recording` | 7 | Screen or audio recording in progress. |
| `privacy` | 7 | Something about capture devices. Client activities of this kind are drawn as ordinary content; the privacy dots of the island come only from the built-in source. |
| `timer` | 6 | A countdown. Without client `actions` it is a host-managed timer: the host adds "+1 min", "Pause"/"Resume" and "Cancel", the wheel changes the remaining time by ±1 min, and at zero the island alerts, shows "Finished" and ends it with `success` and a 60 s dismiss window (shown over fullscreen windows; closed with `expired`). With client actions the host only shows the countdown and marks the activity stale at zero unless the client updates it. |
| `navigation` | 5 | Directions, steps of a guided process. |
| `progress` | 4 | Copying, downloading, building. |
| `media` | 3 | Playback. |
| `notification` | 2 | A message that stays until handled. |
| `status` | 1 | A state worth seeing for a while (connected, charging). |
| `generic` | 0 | Anything else; the default. |
| `hud` | transient | Only through `Flash`. Client transients of this kind are drawn as ordinary content. |

`GetCapabilities` lists the accepted kinds in `kinds`. When a fullscreen window is active, only
what matches the user's "show over fullscreen" list is shown (by default `critical` activities,
calls and finished timers).

### Priorities

| Priority | Use it for |
|---|---|
| `critical` | Something that needs the user now: an incoming call, an alarm. It takes the pill even from the user's chosen primary, interrupts transients and is shown over fullscreen windows and during a pause. Use it sparingly; users can demote kinds that abuse it. |
| `high` | Important ongoing state, such as a recording. |
| `normal` | The default. |
| `low` | Background work the user may glance at, such as a sync. |

### Content slots

The compact pill has a `leading` (left) and a `trailing` (right) part; a detached circle shows
`minimal`. Each is a slot, an `a{sv}`:

| Key | Type | Meaning |
|---|---|---|
| `type` | s | One of the types below; other values fail (`contentTypes` lists what the host accepts). |
| `value` | v | Depends on `type`. |
| `color` | s | `#rrggbb`, `#aarrggbb` or `auto` (default): the accent for data (`progress`, `ring`, `countdown`), the foreground for text and icons. |

| `type` | `value` | Rendering |
|---|---|---|
| `text` | s, ≤ 40 | One line, tabular digits, elided. |
| `icon` | s | Theme icon name or absolute path, same rules as `icon`. |
| `image` | s | Absolute path, same rules as `image`; cropped to a rounded square. |
| `progress` | d, 0 to 1 | A linear bar. |
| `ring` | d, 0 to 1 | A circular ring. |
| `countdown` | x, target time in Unix ms | `m:ss` (`h:mm:ss` from one hour) in compact and in the card, updated once per second while visible; a short form such as `25m` in the circle (seconds below one minute). |
| `glyph` | s, one of `check`, `cross`, `dot`, `play`, `pause`, `moon`, `mic`, `camera`, `screen`, `bell`, `bolt`, `warning`, `timer`, `battery` | A symbol drawn by the host in the slot colour. |
| `none` | none | Empty. |

When a slot is not given, it is derived:

| Slot | Default |
|---|---|
| `leading` | `image` if set, else `icon` if set, else the kind's glyph. In compact it is followed by the title (and, if the preset allows, the width suffices and the activity is not private, by " · subtitle"). |
| `trailing` | The first that applies: the `countdown` or `countup` time, a `ring` from `progress`, a spinner if `indeterminate`, else `none`. |
| `minimal` | The trailing data if it is a countdown or a ring, else the leading icon or image. |

### Expanded card

`expanded` is an `a{sv}` `{layout, leading, trailing, center, bottom}`. Each region is a slot
(`a{sv}`) or a list of up to four slots (`aa{sv}`).

| `layout` | Default composition |
|---|---|
| `standard` (default) | leading: the image or icon; center: title and subtitle; trailing: the data (a large ring or the countdown); bottom: the body (elided to the remaining height), a progress bar if there is progress, the buttons. |
| `media` | leading: the image, large; center: title and subtitle; bottom: a progress bar, then the buttons as round icon buttons. |
| `list` | center: up to six text lines, one slot each. |
| `custom` | Reserved for a later revision; treated as `standard`. |

The order of elements is the same in compact and expanded (leading stays left, trailing stays
right). The card height follows the content within the preset's limits; what does not fit is
elided, and the row of buttons is always visible. Clients cannot supply QML, markup or styles;
every layout is built from these slots, and the exact look comes from the active preset.

### Actions

`actions` is an `aa{sv}` of up to 3 buttons, drawn with equal width in the bottom row of the card
in the given order.

| Key | Type | Meaning |
|---|---|---|
| `id` | s | Required. 1 to 32 characters of `[A-Za-z0-9._:-]`, unique within the activity. Sent back in `ActionInvoked`. |
| `label` | s | Button text, ≤ 32. |
| `icon` | s | Icon, same rules as `icon`. |
| `style` | s | `default`, `destructive` or `toggle`; other values fail. |
| `toggled` | b | State of a `toggle` button. The island shows the value you send; it never flips it itself. |

### Pill-only mode

Users can set the island to keep everything inside its pill (`GetCapabilities` then lists the
feature `pill-only`). Nothing changes in the protocol, but what users see does:

- No card opens, so the body text and the `expanded` regions are not shown. Put what matters into
  `title` and `subtitle`.
- `alert` does not open a card: the activity is put into the pill at once and stays there for the
  alert's 4 s, unless a `critical` one is there.
- An activity that asks for an answer gets its `actions` as buttons inside the pill: priority
  `critical` or `high`, or `sticky` (not `media`). A short `label` reads best there; an action
  with only an `icon` is a round button when the island has a symbol for that icon. Every action
  of every activity is also in the island's context menu, so a question at any priority stays
  answerable.
- Other activities are a count inside the pill instead of circles; `GetState` never reports
  `expanded`, and `secondary` stays empty.

## 8. Transients

A transient is a short heads-up: a level, "Copied", "Layout: English". Create it with
`Flash(a{sv})`.

- Keys. The activity keys (`kind` defaults to `hud`) plus:

  | Key | Type | Default | Meaning |
  |---|---|---|---|
  | `duration` | d | 2.5 | Seconds in the pill, 0.5 to 10 (clamped). |

  Ignored for transients: `actions`, `defaultAction`, `expanded`, `timeout`, `staleAfter`,
  `dismissAfterEnd`, `ttl`, `bound`, `sticky`, `alert`, `token`. Because there is no token, only
  the creating connection can update or end a transient. Client transients have no card; only the
  built-in notification mirror shows transients that expand.
- When it shows. A transient is shown when no `critical` activity is primary, no card is open
  and the island is not paused. It then takes the main pill; the primary moves into the first
  circle and comes back when the transient leaves. Built-in HUDs are exempt and are drawn in place
  instead (in the header of an open card, or in the trailing part of a critical pill).
- Duration. It stays for `duration` seconds. While the pointer is over the island the
  remaining time is frozen; when the pointer leaves it resumes with at least 1 s.
- Merging. A transient with the same `mergeKey` as the shown or a waiting transient of the same
  owner replaces its content in place and restarts its duration; `Flash` returns that transient's
  id. When the size does not change, only the values change: no shape animation, no dissolve.
- Waiting. A new transient of the same kind as the shown one replaces it at once (`replaced`);
  one of another kind waits until the current one leaves. The next one shown is the highest-ranked
  waiting transient (the newest on ties). One that has waited more than 10 s is dropped
  (`expired`). At most 16 can wait: on overflow the lowest-ranked, oldest
  waiting transient is dropped (`evicted`), and if the newcomer would be that one, `Flash` fails
  with `LimitReached`.
- Critical activities. When a critical activity becomes primary while a transient is shown,
  the transient is interrupted and put back in the queue with its remaining time, or dropped
  (`expired`) if less than 0.5 s was left.
- Clicks. A click on a transient ends it (`dismissed`).
- Pause. Transients sent while the island is paused are dropped (`rejected`).

## 9. Errors

Errors use the prefix `io.github.eyotisland.Eyot1.Error.`. The message is a short English
explanation for logs; do not parse it.

| Error | Returned when | Methods |
|---|---|---|
| `InvalidArgument` | A known key with the wrong type; a malformed id or action id; an id with the reserved `eyot.` prefix; an invalid value (priority, style, status, slot type, glyph, colour, negative duration, non-finite number); `countdown` together with `countup`; kind `hud` in `Show`; more than 3 actions or 4 slots in a region; an image or icon path that fails the checks of section 11; a short token. | Show, Update, End, Flash |
| `UnknownActivity` | No activity with this id; for `Update` also when it has already ended. | Update, End |
| `NotOwner` | The activity belongs to another owner and the call carries no valid token. | Show, Update, End |
| `PayloadTooLarge` | The arguments exceed 16 KiB, or are nested too deeply or have too many entries (section 10). | Show, Update, End, Flash |
| `RateLimited` | The connection exceeded its rate limit (20 calls/s, burst 40). The call had no effect; retry later. | Show, Update, End, Flash, List |
| `LimitReached` | The owner already has 8 ongoing activities; or the island holds 32 and nothing can be evicted for the newcomer (it would itself be the lowest-ranked, or all candidates are sticky); or the transient queue is full of higher-ranked entries. | Show, Flash |
| `Disabled` | The user has turned off activities from API clients in the settings. | Show, Flash |

Errors from the D-Bus layer:

- `org.freedesktop.DBus.Error.ServiceUnknown`: Eyot is not installed (and not running).
- `org.freedesktop.DBus.Error.UnknownMethod`: the method does not exist in this revision, or the
  argument signature is wrong (for example `a{ss}` instead of `a{sv}`).
- `org.freedesktop.DBus.Error.NoReply` or `Timeout`: the host did not answer, for example while it
  is starting. Calls are cheap; a timeout of a few seconds is plenty.

## 10. Limits and rate limiting

| Limit | Value | Beyond it |
|---|---|---|
| Payload per call | 16 KiB (`maxPayloadBytes`) | `PayloadTooLarge` |
| Structure of the arguments | nesting depth 6, 256 container entries in total | `PayloadTooLarge` |
| Ongoing activities, all clients | 32 | The lowest-ranked activity is evicted (stale before active, oldest first, never sticky, `evicted`); if none can be, `LimitReached`. |
| Ongoing activities per owner | 8 | `LimitReached` |
| Waiting transients | 16 | The lowest-ranked, oldest waiting one is dropped (`evicted`), or `LimitReached` for the newcomer. |
| Buttons per activity | 3 (`maxActions`) | `InvalidArgument` |
| Slots per card region | 4 (six text lines in the center of `list`) | `InvalidArgument` |
| Calls per connection | 20 per second, burst 40 | `RateLimited` |
| `alert` | once per activity per 10 s | ignored |
| `ttl` | 28800 s (8 h) | clamped |
| `dismissAfterEnd`, `dismissAfter` | 3600 s | clamped |
| Transient `duration` | 0.5 to 10 s | clamped |
| Text | title 120, subtitle 240, body 1000, slot text 40, label 32 | truncated |
| Image and icon files | 4 MiB | `InvalidArgument` |

Payload size is measured while walking the demarshalled arguments: the UTF-8 bytes of every
string (keys included) plus the entries of nested containers. It is close to the size on the wire.

Rate limit. Each connection has a token bucket that refills at 20 calls per second and holds at
most 40. `Show`, `Update`, `End`, `Flash` and `List` take one token each; `GetState`,
`GetCapabilities`, property reads and introspection are free. A call that finds the bucket empty
fails with `RateLimited` and has no effect. Clients should not come near the limit: the island
draws at most one update per frame, so sending progress more than about 10 times a second gains
nothing.

The per-connection limits mean that many short-lived processes (such as repeated `eyotctl` calls)
each get their own bucket and their own count of 8; the total of 32 still applies.

## 11. Content rules and security

- Session bus only, with the bus's default policy: only processes of the same user can call.
  The host listens on no network socket.
- Plain text everywhere. Text is rendered as plain text, never as markup, HTML or Markdown,
  and links are not made clickable. C0 and C1 control characters are removed, except that line
  breaks are kept in `body` and become a space elsewhere, and a tab becomes a space; bidirectional
  overrides and isolates (U+202A to U+202E, U+2066 to U+2069) are removed, and text is NFC-normalised
  before the limits apply.
- Images and icon files. The path must be absolute. After resolving symbolic links it must be
  a regular file outside `/proc`, `/sys` and `/dev`, at most 4 MiB, and PNG, JPEG or SVG by
  content. Files are decoded asynchronously with a capped size, so a large or slow file cannot
  stall the island. If a file turns out unreadable later, the icon or the kind's glyph is shown
  instead and the activity stays.
- Icon names match `[A-Za-z0-9._-]{1,128}` and are looked up in the user's icon theme.
- No URLs. The API accepts no remote URLs, and the host never makes network requests for a
  client. Download remote images yourself and pass a local file.
- No code, no commands. Actions are ids sent back to the client. The host never runs anything
  for a client and never loads client-supplied QML, scripts, styles or shaders.
- No input fields. Activities cannot ask the user to type anything.
- No spoofing of system indicators. Privacy dots and the replacement volume and brightness
  HUDs come only from the built-in sources; client activities of kind `privacy` or `hud` are
  drawn as ordinary content.
- Isolation. `List` returns only your activities, and `ActionInvoked` and `ActivityClosed`
  are targeted. `StateChanged` exposes views and ids, never content.
- Logging. By default the host logs no payload text, only ids, sizes and error names. Tokens are
  never logged and are compared in constant time.

## 12. Examples with gdbus

`gdbus` (from GLib) is available on most systems. It introspects the island first, so it knows the
argument types; inside `a{sv}` every value is a GVariant in angle brackets. A number without a
decimal point is a 32-bit integer in GVariant text, which the host converts for `d` keys; `x` keys
(times) need an explicit `int64` when the value does not fit 32 bits.

Each `gdbus call` is a new connection, so an activity that later calls update needs a token. A
small shell function (it works in bash and zsh) keeps the examples short:

```sh
eyot1() {
  method=$1; shift
  gdbus call --session --dest io.github.eyotisland.Eyot \
    --object-path /io/github/eyotisland/Eyot \
    --method "io.github.eyotisland.Eyot1.$method" "$@"
}
TOKEN=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
```

Show a build with progress:

```sh
eyot1 Show 'myscript.build' \
  "{'kind': <'progress'>, 'title': <'Building'>, 'subtitle': <'release'>,
    'icon': <'run-build'>, 'progress': <0.0>, 'token': <'$TOKEN'>}"
# ('myscript.build',)
```

Update it (each call is another connection, hence the token):

```sh
eyot1 Update 'myscript.build' "{'progress': <0.6>, 'subtitle': <'linking'>, 'token': <'$TOKEN'>}"
# ()
```

End it with a check that stays for 3 seconds:

```sh
eyot1 End 'myscript.build' "{'status': <'success'>, 'dismissAfter': <3.0>, 'token': <'$TOKEN'>}"
```

A host-managed timer (times are Unix milliseconds, an `x`):

```sh
END_MS=$(( ($(date +%s) + 25 * 60) * 1000 ))
eyot1 Show 'myscript.tea' \
  "{'kind': <'timer'>, 'title': <'Tea'>, 'countdown': <int64 $END_MS>, 'token': <'$TOKEN'>}"
```

Custom compact content:

```sh
eyot1 Show 'myscript.queue' \
  "{'title': <'Print queue'>, 'icon': <'printer'>,
    'trailing': <{'type': <'text'>, 'value': <'3 left'>}>,
    'minimal': <{'type': <'glyph'>, 'value': <'bell'>}>, 'token': <'$TOKEN'>}"
```

Buttons are an `aa{sv}`, for example
`'actions': <[{'id': <'stop'>, 'label': <'Stop'>, 'style': <'destructive'>}]>`. Someone has to stay
connected to receive the presses (see below).

A transient:

```sh
eyot1 Flash "{'icon': <'edit-copy'>, 'title': <'Copied'>, 'duration': <1.5>}"
# ('a-17',)
```

The state and the capabilities:

```sh
eyot1 GetState
# ({'view': <'compact'>, 'primary': <'myscript.build'>, 'secondary': <@as []>,
#   'expanded': <false>, 'pinned': <false>, 'paused': <false>, 'count': <uint32 1>},)
eyot1 GetCapabilities
```

The properties and the introspection data:

```sh
gdbus call --session --dest io.github.eyotisland.Eyot --object-path /io/github/eyotisland/Eyot \
  --method org.freedesktop.DBus.Properties.GetAll io.github.eyotisland.Eyot1
gdbus introspect --session --dest io.github.eyotisland.Eyot --object-path /io/github/eyotisland/Eyot
```

The broadcast state:

```sh
gdbus monitor --session --dest io.github.eyotisland.Eyot
```

`gdbus monitor` shows `StateChanged` and `PropertiesChanged`, but not `ActionInvoked` or
`ActivityClosed`: those are targeted, and a `gdbus call` process exits right after its call. To
wait for a button press from a shell script, use `eyotctl show --wait`; from a program, stay
connected (next section).

## 13. Example in Python

With GLib's GIO bindings (PyGObject). The process stays connected, so it owns its activity and
receives the signals without a token. With `bound` the activity disappears if the script dies.

```python
#!/usr/bin/env python3
from gi.repository import Gio, GLib

NAME = "io.github.eyotisland.Eyot"
PATH = "/io/github/eyotisland/Eyot"
IFACE = "io.github.eyotisland.Eyot1"
ACTIVITY = "example.deploy"

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
loop = GLib.MainLoop()
outcome = []

def on_signal(conn, sender, path, iface, signal, params):
    activity_id, value = params.unpack()
    if activity_id == ACTIVITY:
        outcome[:] = [signal, value]  # ["ActionInvoked", "deploy"] or ["ActivityClosed", "dismissed"]
        loop.quit()

# Subscribe before showing, so that no signal can be missed.
for member in ("ActionInvoked", "ActivityClosed"):
    bus.signal_subscribe(NAME, IFACE, member, PATH, None,
                         Gio.DBusSignalFlags.NONE, on_signal)

activity = {
    "title": GLib.Variant("s", "Deploy to staging?"),
    "icon": GLib.Variant("s", "cloud-upload"),
    "priority": GLib.Variant("s", "high"),
    "alert": GLib.Variant("b", True),
    "bound": GLib.Variant("b", True),
    "actions": GLib.Variant("aa{sv}", [
        {"id": GLib.Variant("s", "deploy"), "label": GLib.Variant("s", "Deploy")},
        {"id": GLib.Variant("s", "later"), "label": GLib.Variant("s", "Later")},
    ]),
}
bus.call_sync(NAME, PATH, IFACE, "Show",
              GLib.Variant("(sa{sv})", (ACTIVITY, activity)),
              GLib.VariantType("(s)"), Gio.DBusCallFlags.NONE, 5000, None)
loop.run()
print(*outcome)
if outcome[0] == "ActionInvoked":    # still on screen: end it with a check
    bus.call_sync(NAME, PATH, IFACE, "End",
                  GLib.Variant("(sa{sv})", (ACTIVITY, {"status": GLib.Variant("s", "success")})),
                  None, Gio.DBusCallFlags.NONE, 5000, None)
```

More examples, in shell and Python, live in [`examples/`](../examples/).

## 14. eyotctl

`eyotctl` is the command-line client shipped with Eyot: a small C++ program (QtCore and QtDBus
only) that types every value from a key schema, so shell scripts never deal with GVariant syntax.

### Commands

| Command | Effect | Output |
|---|---|---|
| `eyotctl show [options]` | `Show`; the id from `--id`, or generated | the id |
| `eyotctl update ID [options]` | `Update` with the stored token | none |
| `eyotctl end ID [--status S] [--dismiss-after DURATION] [options]` | `End`; display options become `final` | none |
| `eyotctl flash [options] [--duration DURATION]` | `Flash` | the id |
| `eyotctl list [--json]` | Claims every activity it has a stored token for, then `List` | table or JSON |
| `eyotctl state [--json]` | `GetState` | `key=value` lines or JSON |
| `eyotctl caps [--json]` | `GetCapabilities` | `key=value` lines or JSON |
| `eyotctl watch [ID]` | Prints `StateChanged`; with ID, also claims that activity and prints its signals | one line per signal |
| `eyotctl timer DURATION [LABEL]` | Starts a host-managed timer | the id |
| `eyotctl run [options] -- CMD [ARGS…]` | Shows an activity while CMD runs | CMD's own output, untouched |
| `eyotctl settings` | Starts `eyot --settings` detached | none |
| `eyotctl version` | Prints its own version and the host's `apiVersion` | text |

### Options

| Option | Key | Notes |
|---|---|---|
| `--id ID` | the method's `id` | For `show`; without it the host generates an id. |
| `--title TEXT`, `--subtitle TEXT` | `title`, `subtitle` | |
| `--icon NAME\|PATH`, `--image PATH` | `icon`, `image` | Relative paths are made absolute. |
| `--progress P` | `progress` | `0.4` or `40%`; `-1` clears it. |
| `--priority critical\|high\|normal\|low` | `priority` | |
| `--kind KIND`, `--accent COLOR` | `kind`, `accent` | |
| `--timeout DURATION` | `timeout` | |
| `--action ID:LABEL[:ICON]` | `actions` | Repeatable, up to 3. |
| `--json FILE\|-` | any | Raw keys from a JSON object in a file or on standard input; the explicit options above override them. |
| `--wait` | | After the call, wait for the first `ActionInvoked` or `ActivityClosed` of this activity, print the outcome and exit. |
| `--status S`, `--dismiss-after DURATION` | `End` options | `end` only. |
| `--duration DURATION` | `duration` | `flash` only. |

Durations: `90`, `90s`, `25m`, `1h30m`, `10:00` (m:ss) or `1:30:00` (h:mm:ss).

JSON typing. A string becomes `s`, a boolean `b`, a number the type of the key's schema (an
`x` for `countdown`, a `d` for `progress`), an object `a{sv}`, an array of objects `aa{sv}`. A
number under an unknown key becomes `x` if it is an integer and `d` otherwise; an array of strings
becomes `as`.

### Tokens

- Every activity `eyotctl` creates gets a random token (32 bytes from the system random generator,
  base64url). It is stored in `~/.local/state/eyot/ctl/<id>` (in `$XDG_STATE_HOME` if set), file
  mode 0600 in a directory with mode 0700, and removed when the activity closes. So `update`, `end`
  and `watch` work from any shell.
- Activities created by `eyotctl` are never `bound`: the process usually exits right after the
  call.

### Output and exit status

- `show`, `flash` and `timer` print the activity id.
- With `--wait`, a second line follows: `action ACTION` or `closed REASON`.
- `watch` prints `state …`, `action ID ACTION` and `closed ID REASON`, one line per signal.

| Exit status | Meaning |
|---|---|
| 0 | Success. |
| 1 | The island returned an error; the D-Bus error name is printed on standard error. |
| 2 | Usage error. |
| 3 | The island is not available (not running, and activation failed). |
| 130 | `--wait` was interrupted by Ctrl+C; the activity stays. |

`run` exits with the status of CMD instead: 127 if CMD was not found, 128 + N if it was killed by
signal N.

### run and timer

- `eyotctl run [options] -- CMD [ARGS…]` shows an indeterminate `progress` activity while CMD
  runs (the title from `--title`, else the command name). When CMD exits it ends the activity with
  `success` ("Finished in m:ss") or `error` ("Exit code N"), dismissed after 4 s. SIGINT, SIGTERM
  and SIGHUP are forwarded to CMD; if CMD is killed by a signal the activity ends with
  `cancelled`. CMD's output is never touched.
- `eyotctl timer DURATION [LABEL]` starts a host-managed timer (kind `timer`, `countdown` set, no
  actions). The host does the rest (section 7, kinds). `eyotctl end ID` cancels it.

### Examples

```sh
# A build with progress
eyotctl show --id myscript.build --kind progress --title "Building" --icon run-build --progress 0
eyotctl update myscript.build --progress 60%
eyotctl end myscript.build --status success --dismiss-after 3

# Short feedback
eyotctl flash --icon edit-copy --title "Copied" --duration 1.5

# Ask a question and act on the answer
answer=$(eyotctl show --id myscript.deploy --title "Deploy to staging?" --priority high \
           --action deploy:Deploy --action later:Later --wait | tail -n 1)
[ "$answer" = "action deploy" ] && ./deploy.sh

# A tea timer
eyotctl timer 4m "Tea"

# Wrap a long command
eyotctl run --title "Backup" -- rsync -a src/ dest/

# Raw keys from JSON
echo '{"title": "Print queue", "trailing": {"type": "text", "value": "3 left"}}' |
  eyotctl show --id myscript.queue --json -

# Follow the island and one activity
eyotctl watch myscript.deploy
```

## 15. Notes for client authors

- Pick a stable id with your own prefix, and use `Show` both to create and to re-send the full
  state. Re-running your script then does the right thing.
- Use a token if more than one process (or more than one `gdbus` call) touches the activity.
  Use `bound` if the activity is meaningless without your process.
- End what you start, with a `status`. Do not rely on `ttl`; it is a safety net.
- Use `Update` for changing values. Text and value changes are drawn in place without a shape
  animation; more than about 10 updates per second gain nothing.
- Do not inflate priorities. `critical` is for things that need the user now. Order within a
  level with `relevance`.
- Handle unknown values in what you receive, and check `GetCapabilities` before you use
  features of a later revision.
- The island may be absent. Treat `ServiceUnknown` as "not installed" and carry on.
- The card may never open (feature `pill-only`): a question should be clear from its title,
  subtitle and button labels alone.
- Qt clients can generate a proxy with
  `qdbusxml2cpp -p eyot1 dbus/io.github.eyotisland.Eyot1.xml`. `List` returns
  `QList<QVariantMap>`; call `qDBusRegisterMetaType<QList<QVariantMap>>()` once before using it.
  Nested values (slots, actions) arrive as `QDBusArgument` inside the `QVariant` and must be
  demarshalled.

## 16. Panel interface

The companion panel widget (`plasmoid/`) keeps the island's place in a panel. It talks
to the host through a second interface on its own object; any client may use it the same way.

| | |
|---|---|
| Bus name | `io.github.eyotisland.Eyot` (as above) |
| Object | `/io/github/eyotisland/Eyot/Panel` |
| Interface | `io.github.eyotisland.Eyot1.Panel` ([XML](../dbus/io.github.eyotisland.Eyot1.Panel.xml)) |
| Detect | `panel` in `features` of `GetCapabilities` |

An anchor is the place of a widget on its screen, registered by the widget's connection. It is
runtime state: it goes when the widget releases it or when its connection leaves the bus (the
shell quits). Nothing is written to the settings. While a screen has an anchor on a top edge and
`placement.followAnchor` is on (default), the island sits on it: centred on the widget, fitted into
the panel's thickness. Without anchors the island is placed by `placement.mode`.

### Methods

| Method | Description |
|---|---|
| `SetAnchor(s id, a{sv} place)` | Registers or moves the caller's anchor `id` (1 to 64 of `A-Z a-z 0-9 _ . : -`). Errors: `InvalidArgument`, `LimitReached` (4 per connection, 16 in all), `RateLimited`. |
| `ReleaseAnchor(s id)` | Removes the caller's anchor; an unknown id is not an error. |
| `SetHidden(b hidden)` | `true` hides the island until it is shown again (the pause of `Eyot1` without an end; it survives a restart); `false` shows it. |
| `OpenSettings()` | Opens the settings window. |
| `Restart()` | Replies, then the host quits with exit status 75. The systemd unit starts it again; otherwise start it by D-Bus activation (any call to the bus name) once the name is gone. |

Keys of `place` (logical pixels; `x` and `y` relative to the screen's top-left corner). Numbers may
be any D-Bus integer type or a whole double; unknown keys are ignored.

| Key | Type | Required | Meaning |
|---|---|---|---|
| `x`, `y` | i | yes | The widget's top-left corner on its screen. |
| `width`, `height` | i | yes | The widget's size, at least 1. |
| `edge` | s | yes | `top`, `bottom`, `left` or `right`: the panel's edge. Only `top` is followed. |
| `thickness` | i | no | The panel's thickness; 0 or missing = the widget's height (width on vertical panels). |
| `screen` | s | no | The screen's (output's) name, as Qt and the shell report it. |
| `screenX`, `screenY`, `screenWidth`, `screenHeight` | i | no | The screen's geometry; used to find the screen when it has no name. |
| `floating` | b | no | The panel floats. |
| `clickThrough` | b | no | Revision 2. The widget beneath takes the clicks on the island at rest and on the clock in the middle of a compact pill (below). Default false. |

A clock as the anchor. A widget that has a popup of its own, such as a panel clock
with a calendar, sets `clickThrough`: clicks on the resting island and on the clock in the middle
of a compact pill then go through the island to the widget, which opens its popup as usual; the
rest of a pill, cards and HUDs stay the island's. Check for `panel-click-through` in `features`
first: an older host ignores the key and keeps the clicks. Such a widget keeps `RestWidth` free and
draws nothing while `Following` is true and `Hidden` is false; otherwise it shows itself as
before. With `threePart.align: "center"` the island keeps the time on the widget's centre and
`RestWidth` includes the empty room on the other side, as a clock that centres its time does.

### Properties

All emit `org.freedesktop.DBus.Properties.PropertiesChanged`; changes made together come in one
signal.

| Property | Type | Description |
|---|---|---|
| `RestWidth` | i | Width of the island at rest (idle) on the anchored screen, else on the first screen; 0 before it is known. The widget keeps this much room. A capsule that sits off the centre (`threePart.align: "center"`) counts twice its offset. |
| `RestHeight` | i | Height of the island at rest; 0 before it is known. |
| `Hidden` | b | The island is hidden or paused (same as `Eyot1.Paused`). |
| `Following` | b | The island sits on an anchor on at least one screen. |
| `Anchors` | as | Registered anchors as `owner/id` (owner = unique bus name), oldest first. |

### Example

```sh
# a widget 120 px wide at x = 900 in a 34 px top panel of output Virtual-1
gdbus call --session --dest io.github.eyotisland.Eyot --object-path /io/github/eyotisland/Eyot/Panel \
  --method io.github.eyotisland.Eyot1.Panel.SetAnchor demo \
  "{'x': <900>, 'y': <4>, 'width': <120>, 'height': <26>, 'thickness': <34>, 'edge': <'top'>, 'screen': <'Virtual-1'>}"
gdbus introspect --session --dest io.github.eyotisland.Eyot --object-path /io/github/eyotisland/Eyot/Panel
```

The anchor of a `gdbus` call goes as soon as `gdbus` exits: it lives only as long as its
connection. Keep a connection open (as the widget does) to keep the island on a place.
