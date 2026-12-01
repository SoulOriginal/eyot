<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Themes and presets

Everything you see in the island comes from design tokens: about ninety named values such
as `shape.height`, `color.accent` or `expanded.radius`. A preset is a JSON file with a set of
tokens. Behaviour (timeouts, sources, placement, animation style) is not part of a preset; it lives
in `settings.json`. The built-in preset files listed below show the value of every token.

## Built-in presets

| Id | Look | File |
|---|---|---|
| `three-part` (default) | Capsule: date, time at the centre, status cluster; colours from the Plasma scheme | [presets/three-part.json](../presets/three-part.json) |
| `classic` | Opaque black pill, white text, hidden when idle | [presets/classic.json](../presets/classic.json) |
| `glass` | Translucent glass, background blur, gradient edge, teal accent | [presets/glass.json](../presets/glass.json) |
| `clean` | Plain black 28 px capsule, no edge or shadow, fits a top panel | [presets/clean.json](../presets/clean.json) |

The built-in presets are compiled into the host and are read-only. The files in `presets/` are the
same sets, under CC0, so you can copy them freely.

Every preset also works in pill-only mode (setting `presentation.mode = pill`). It is a behaviour
setting and not part of a preset: no card opens and nothing leaves the pill. There the look comes from the pill's tokens alone: `shape.*` and
`compact.*` (the buttons of an activity that asks for an answer and the "+N" count take the
trailing part, so `compact.maxWidth` decides how much of the title stays), `hud.barHeight` (the
level of volume and brightness inside the pill) and the colours. `expanded.*` and `minimal.*` are
not used while the mode is on.

## Token groups

| Group | Examples | Controls |
|---|---|---|
| `shape.*` | `height`, `radius` (`pill` = height / 2), `topMargin`, `paddingX`, `partGap` | The pill line |
| `compact.*` | `center` (`none`, `gap`, `clock`), `maxWidth`, `showSubtitle` | One activity |
| `minimal.*` | `size`, `gap` | The detached circle |
| `expanded.*` | `width`, `minHeight`, `maxHeight`, `radius`, `paddingX` | The card |
| `hud.*`, `ring.*` | `hud.width`, `hud.barHeight`, `ring.width` | HUDs and progress rings |
| `idle.*` | `mode` (`hidden`, `pill`, `clock`, `threePart`), `pillWidth`, `card` | The island at rest |
| `color.*` | `background`, `foreground`, `foregroundDim`, `accent`, `positive`, `negative`, `warning`, `micDot`, `cameraDot`, `screenDot`, `blurFallback` | Colours |
| `edge.*`, `blur.*`, `shadow.*` | `edge.width`, `edge.gradient`, `edge.keyline`, `edge.highlightTop`, `blur.enabled`, `shadow.blur` | Edge, glass and depth |
| `font.*` | `family`, `titleSize`, `titleWeight`, `tabularDigits` | Text |
| `threePart.*` | `left`, `center`, `right` (`date`, `time`, `status`, `none`), `mirrorWidths`, `align` (`shape`, `center`), `dateFormat`, `timeFormat`, `locale` (the language of dates and times, empty: the system's), `statusItems` | The three-part capsule and the clock |
| `media.*` | `artRadius`, `expandedArtSize`, `eqBars`, `eqMaxHeight` | Music |
| `motion.*` | `springs`, `grow`, `shrink`, `split`, `contentBlur`, `gooRadius` | Spring profiles and their roles |

Value types: whole logical pixels; colours as `#rrggbb` or `#aarrggbb` (alpha first) or `auto`;
some colours also accept `none`. Date and time formats are Qt format strings (`ddd, d MMMM`,
`hh:mm`). Out-of-range values fall back to the inherited value with a warning.

## `auto`: following the Plasma theme

`auto` colours and `font.family: auto` are read from the Plasma colour scheme (`kdeglobals`) and
follow it live when you change the scheme or the accent colour:

| Token | Taken from |
|---|---|
| `color.background` | Header background (else window background), alpha `b8` |
| `color.blurFallback` | The same colour, alpha `e6` |
| `color.foreground`, `color.foregroundDim` | Header text (else window text); the dim one at 75 % |
| `color.accent` | The accent colour, else the selection colour |
| `color.positive`, `color.negative`, `color.warning` | The scheme's positive, negative and neutral text |
| `edge.color` | Foreground at 10 % |
| `font.family` | Plasma's general font |

So a preset that keeps these tokens at `auto`, as `three-part` does, fits any colour scheme
without changes. Fix a colour when the island must look the same everywhere.

## Writing a preset

A preset names a parent with `extends` and lists only the tokens it changes:

```json
{
  "schemaVersion": 1,
  "id": "warm-glass",
  "name": "Warm glass",
  "description": "Glass with an amber accent, a larger card and no shadow.",
  "extends": "glass",
  "tokens": {
    "color": { "accent": "#ffffb86c" },
    "expanded": { "radius": 32, "width": 440 },
    "shadow": { "color": "none", "blur": 0 },
    "media": { "eqBars": 5 }
  }
}
```

Rules:

- `schemaVersion` is required. Older versions are migrated; a newer one is refused and the last
  good preset stays active.
- `id`: `[a-z0-9-]{1,40}`. Built-in ids are reserved; an imported preset with a taken id is
  renamed `<id>-2`.
- `name` ≤ 64 characters, `description` ≤ 240.
- `extends`: a built-in or user preset (default `classic`); chains up to depth 4, no cycles.
- `tokens`: nested objects whose paths are the token names. Unknown tokens are ignored with a
  warning.
- File size ≤ 64 KiB.

Put the file into `~/.config/eyot/presets/` (or import it, below) and choose it on the
Appearance page or with `"preset": "warm-glass"` in `~/.config/eyot/settings.json`. The island
applies changes to these files live.

### More examples

A three-part capsule that keeps the Plasma colours but is attached to the screen edge and shows the
time on the left:

```json
{
  "schemaVersion": 1, "id": "edge-clock", "name": "Edge clock", "extends": "three-part",
  "tokens": {
    "shape": { "attached": true, "height": 30 },
    "threePart": { "left": "time", "center": "date", "timeFormat": "HH:mm" }
  }
}
```

A calmer motion profile (all shapes without bounce, slower content change):

```json
{
  "schemaVersion": 1, "id": "calm", "name": "Calm", "extends": "three-part",
  "tokens": {
    "motion": {
      "springs": { "gentle": { "duration": 0.6, "bounce": 0 } },
      "grow": "gentle", "split": "gentle", "contentBlur": 6
    }
  }
}
```

To choose which effects run (bounce, blur, viscous shader), use the animation style in the
settings rather than a preset: `off`, `simple`, `smooth` or `expressive`.

## In the settings window

On the Presets page:

- Use makes a preset active.
- Duplicate creates a user copy you can edit. Editing a token of a built-in preset on the
  Appearance page creates `<id>-custom` automatically.
- Rename and Delete (not the active one, nor a parent of another preset).
- Import… reads a JSON file, checks it and adds it to `~/.config/eyot/presets/`.
- Export writes the fully resolved token set of a preset (with `auto` kept as `auto`,
  `"extends": null`), so the file works on its own on another machine. Exporting the active preset
  includes your token overrides.
- Restore factory settings goes back to the defaults.

Token changes on the Appearance page wait for Apply; the live preview shows them at once.

## Fitting the island into a theme

- Match the panel: choose `clean` or set `shape.height` to your panel's thickness minus a few
  pixels, and use `placement.mode = in-top-panel` or the panel widget.
- Match the shape language of your theme: `expanded.radius`, `shape.radius` (a number for a
  rounded rectangle instead of a pill) and `edge.*`.
- Look like a panel clock that keeps its time in the middle of the screen: `threePart.right:
  "none"`, `threePart.mirrorWidths: false` and `threePart.align: "center"` give a capsule around
  date and time whose time stays on the centre; activities grow around the time. A clock widget
  can be the island's anchor and keep its own popup (see the panel interface in
  [api.md](api.md)).
- For glass themes keep `blur.enabled: true` and a translucent `color.background`; set
  `color.blurFallback` to an opaque colour for compositors without blur.
- Keep `font.tabularDigits: true`; otherwise times and percentages make the pill twitch.

Presets are data under CC0 when shipped with Eyot; your own presets can use any licence.
