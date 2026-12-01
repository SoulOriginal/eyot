// SPDX-License-Identifier: GPL-3.0-or-later
//
// Where the island sits vertically on its screen:
//   screen-top    below the panels (exclusive zone 0, the default);
//   in-top-panel  over the middle of a top panel, in place of its clock: the surface ignores the
//                 panels' exclusive zones (exclusive zone -1), the pill is centred vertically in
//                 the panel's band and its height fits the panel's thickness; cards, HUDs and the
//                 menu grow downwards from there, over the windows.
// The panel thickness is "auto" (found by the host through the shell's scripting interface, at
// start and when screens or the panel configuration change) or a number of pixels.
//   anchored while the panel widget has registered its place on a screen and
//                 placement.followAnchor is on: as in-top-panel, but in the widget's panel band and
//                 centred horizontally on the widget. The anchor is runtime state; when it goes,
//                 the screen is placed by placement.mode again. An anchor with clickThrough lets
//                 the widget beneath take the clicks on the resting island.
//
// Pure module: no Qt imports.

export const MODES = ["screen-top", "in-top-panel"];
export const DEFAULTS = Object.freeze({ mode: "screen-top", panelThickness: "auto", panelInset: 2,
                                        followAnchor: true });
export const MIN_THICKNESS = 16;
export const MAX_THICKNESS = 160;
/** The pill never gets lower than this, even in a thinner panel. */
export const MIN_PILL = 16;
/** Icons and art in a fitted pill keep at least this size (shape.contentInset shrinks first). */
export const MIN_ICON = 14;
/** Gap between a floating panel and the screen edge (Plasma's floating margin). */
export const FLOATING_GAP = 8;

function int(v, lo, hi) {
    const n = Number(v);
    if (!Number.isFinite(n))
        return null;
    const r = Math.round(n);
    return r >= lo && r <= hi ? r : null;
}

/** settings.placement normalised: {mode, panelThickness: "auto" | px, panelInset, followAnchor}. */
export function settings(raw) {
    const s = raw && typeof raw === "object" ? raw : {};
    const thickness = s.panelThickness === "auto" || s.panelThickness === undefined
        ? "auto" : int(s.panelThickness, MIN_THICKNESS, MAX_THICKNESS);
    const inset = int(s.panelInset, 0, 16);
    return {
        mode: MODES.indexOf(s.mode) >= 0 ? s.mode : DEFAULTS.mode,
        panelThickness: thickness === null ? "auto" : thickness,
        panelInset: inset === null ? DEFAULTS.panelInset : inset,
        followAnchor: s.followAnchor !== false
    };
}

function rectOf(g) {
    if (!g || typeof g !== "object")
        return null;
    if (Array.isArray(g) || (typeof g.length === "number" && g.length === 4))
        return { x: Number(g[0]), y: Number(g[1]), width: Number(g[2]), height: Number(g[3]) };
    return { x: Number(g.x), y: Number(g.y), width: Number(g.width), height: Number(g.height) };
}

function sameRect(a, b) {
    return !!a && !!b && Math.abs(a.x - b.x) < 1 && Math.abs(a.y - b.y) < 1
        && Math.abs(a.width - b.width) < 1 && Math.abs(a.height - b.height) < 1;
}

/**
 * The top panel of a screen among the panels the host found. `panels` is a list of
 * {location, thickness, floating, hiding, screen: {x, y, width, height}} (the panel's screen
 * geometry in logical pixels); `screen` is the island surface's screen geometry. With several
 * top panels on the screen the thickest wins. Returns {thickness, bandTop, floating, hiding}
 * or null.
 */
export function topPanel(panels, screen) {
    const s = rectOf(screen);
    let best = null;
    const list = panels && typeof panels.length === "number" ? Array.prototype.slice.call(panels) : [];
    for (const p of list) {
        if (!p || p.location !== "top")
            continue;
        if (s && !sameRect(rectOf(p.screen), s))
            continue;
        const t = int(p.thickness, 1, 1000);
        if (t === null)
            continue;
        if (!best || t > best.thickness)
            best = { thickness: t, bandTop: p.floating === true ? FLOATING_GAP : 0,
                     floating: p.floating === true, hiding: typeof p.hiding === "string" ? p.hiding : "none" };
    }
    return best;
}

/**
 * The placement of one surface.
 *   raw     settings.placement
 *   probe   {ok, panels, error, pending} from the host (ok false: the shell could not be asked;
 *           pending: no answer yet)
 *   screen  the surface's screen geometry
 *   anchor  the panel widget's anchor on this screen (anchorFor), or null
 * Returns {mode, active, thickness, bandTop, inset, exclusiveZone, source, reason, centreX} (on an
 * anchor also `clickThrough`):
 * `active` is true when the island really sits in a panel band; otherwise it is placed as in
 * screen-top and `reason` says why (for Diagnostics). `centreX` is the island's horizontal
 * centre relative to the screen when it sits on an anchor, else -1 (the middle of the screen).
 */
export function resolve(raw, probe, screen, anchor) {
    const s = settings(raw);
    const out = { mode: s.mode, active: false, thickness: 0, bandTop: 0, inset: s.panelInset,
                  exclusiveZone: 0, source: "", reason: "", centreX: -1 };
    if (s.followAnchor && anchor && typeof anchor === "object") {
        const a = anchored(anchor, s.panelInset);
        if (a)
            return a;
        out.reason = "the panel widget is not in a top panel";
    }
    if (s.mode !== "in-top-panel")
        return out;
    if (s.panelThickness !== "auto") {
        return Object.assign(out, { active: true, thickness: s.panelThickness, exclusiveZone: -1,
                                    source: "manual" });
    }
    if (!probe || probe.ok !== true) {
        // before the host's first answer there is nothing to report yet
        out.reason = !probe || probe.pending === true ? ""
                   : "the panels could not be read: " + (probe.error || "no answer");
        return out;
    }
    const p = topPanel(probe.panels, screen);
    if (!p) {
        out.reason = "no top panel on this screen";
        return out;
    }
    return Object.assign(out, { active: true, thickness: Math.max(MIN_THICKNESS, p.thickness),
                                bandTop: p.bandTop, exclusiveZone: -1, source: "auto" });
}

// ---- anchors of the panel widget --------------------------------------------------

/**
 * The anchor the island follows on a screen: the newest registered anchor whose screen has this
 * name, or, when names are missing, this geometry. `anchors` as the host lists them (oldest first).
 */
export function anchorFor(anchors, screenName, screen) {
    const list = anchors && typeof anchors.length === "number" ? Array.prototype.slice.call(anchors) : [];
    const s = rectOf(screen);
    for (let i = list.length - 1; i >= 0; --i) {
        const a = list[i];
        if (!a || typeof a !== "object")
            continue;
        const name = typeof a.screen === "string" ? a.screen : "";
        if (name !== "" && screenName) {
            if (name === screenName)
                return a;
            continue;
        }
        if (s && Number(a.screenWidth) > 0
                && sameRect({ x: Number(a.screenX), y: Number(a.screenY), width: Number(a.screenWidth),
                              height: Number(a.screenHeight) }, s))
            return a;
    }
    return null;
}

/** The placement on an anchor in a top panel, or null when the anchor cannot be followed. */
export function anchored(a, inset) {
    if (!a || a.edge !== "top")
        return null;
    const w = Number(a.width);
    const h = Number(a.height);
    const x = Number(a.x);
    const y = Number(a.y);
    if (!(w > 0) || !(h > 0) || !Number.isFinite(x) || !Number.isFinite(y))
        return null;
    const t0 = int(a.thickness, 1, 1000);
    const thickness = Math.min(MAX_THICKNESS, Math.max(MIN_THICKNESS, t0 === null ? Math.round(h) : t0));
    // the band of the panel's thickness, centred on the widget (a floating panel's gap included)
    const bandTop = Math.max(0, Math.round(y + h / 2 - thickness / 2));
    return { mode: "anchored", active: true, thickness: thickness, bandTop: bandTop,
             inset: Number.isFinite(Number(inset)) ? Number(inset) : DEFAULTS.panelInset, exclusiveZone: -1,
             source: "anchor", reason: "", centreX: Math.round(x + w / 2),
             clickThrough: a.clickThrough === true };
}

/**
 * The surface's left margin for a centre on the screen: the surface keeps its width, its middle
 * is on `centreX` where it fits, else it touches the screen's edge (the view then moves the island
 * inside it, IslandView.anchorX). -1 = no anchor (the surface stays centred by the compositor).
 */
export function surfaceLeft(centreX, surfaceWidth, screenWidth) {
    const c = Number(centreX);
    if (!Number.isFinite(c) || c < 0)
        return -1;
    const ws = Math.max(0, Number(surfaceWidth) || 0);
    const sw = Math.max(ws, Number(screenWidth) || 0);
    return Math.max(0, Math.min(sw - ws, Math.round(c - ws / 2)));
}

function copy(v) {
    return JSON.parse(JSON.stringify(v));
}

function group(t, name) {
    if (!t[name] || typeof t[name] !== "object")
        t[name] = {};
    return t[name];
}

/**
 * Resolved tokens (nested, as tokens.mjs gives them) fitted into the panel band: the pill
 * height becomes min(shape.height, thickness - 2 inset) (at least MIN_PILL), the top margin
 * centres it in the band, `attached` is off, circles, icons, the equaliser and the pill's text
 * shrink with it. Cards, HUD width and colours are unchanged. Returns `tokens` itself when the
 * placement is not active.
 */
export function fitTokens(tokens, placement) {
    if (!placement || placement.active !== true || !tokens || typeof tokens !== "object")
        return tokens;
    const t = copy(tokens);
    const shape = group(t, "shape");
    const h0 = Number(shape.height) > 0 ? Number(shape.height) : 34;
    const room = placement.thickness - 2 * placement.inset;
    const h = Math.max(MIN_PILL, Math.min(h0, Math.floor(room)));
    const r0 = Number(shape.radius);
    shape.radius = !Number.isFinite(r0) || r0 >= h0 / 2 - 0.01 ? h / 2 : Math.min(r0, h / 2);
    shape.height = h;
    shape.attached = false;
    shape.topMargin = placement.bandTop + Math.max(0, Math.floor((placement.thickness - h) / 2));
    const inset0 = Number(shape.contentInset) >= 0 ? Number(shape.contentInset) : 6;
    shape.contentInset = Math.min(inset0, Math.max(2, Math.floor((h - MIN_ICON) / 2)));

    const minimal = group(t, "minimal");
    const size0 = Number(minimal.size) > 0 ? Number(minimal.size) : h0;
    const size = Math.min(size0, h);
    const max0 = Number(minimal.maxWidth) > 0 ? Number(minimal.maxWidth) : size0;
    minimal.size = size;
    minimal.maxWidth = Math.max(size, max0 - (size0 - size));

    // text of the pill: at most 60 % of its height (a 28 px pill keeps 16 px)
    const textMax = Math.max(9, Math.floor(h * 0.6));
    const tp = group(t, "threePart");
    for (const k of ["dateSize", "timeSize"]) {
        if (Number(tp[k]) > textMax)
            tp[k] = textMax;
    }
    const font = group(t, "font");
    for (const k of ["titleSize", "subtitleSize"]) {
        if (Number(font[k]) > textMax)
            font[k] = textMax;
    }
    const media = group(t, "media");
    const eqRoom = h - 2 * shape.contentInset;
    if (Number(media.eqMaxHeight) > eqRoom)
        media.eqMaxHeight = Math.max(4, eqRoom);
    return t;
}
