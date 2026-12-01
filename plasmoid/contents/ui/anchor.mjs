// SPDX-License-Identifier: GPL-3.0-or-later
//
// Pure helpers of the panel widget: the anchor it reports to the island and the width
// it keeps free. No Qt imports, so that the tests can run them headless.

/** Plasma's Types.Location values (org.kde.plasma.core) → the edge names of the Panel interface. */
const EDGES = { 3: "top", 4: "bottom", 5: "left", 6: "right" };

export function edgeOf(location) {
    return EDGES[Number(location)] || "";
}

function int(v) {
    const n = Number(v);
    return Number.isFinite(n) ? Math.round(n) : 0;
}

/**
 * The dictionary for SetAnchor, or null when the widget is not in a panel or has no size yet.
 *   global     {x, y}: the widget's top-left corner in global logical coordinates
 *   width, height  the widget's size
 *   screen     {x, y, width, height}: its screen's geometry (global logical coordinates)
 *   screenName the screen's (output's) name
 *   location   Plasma's Types.Location of the containment
 *   thickness  the panel's thickness (0 = unknown: the widget's own height or width is used)
 *   floating   whether the panel floats
 * x and y are relative to the screen; all numbers are integers (D-Bus type i).
 */
export function anchor(g) {
    if (!g || !g.global || !g.screen)
        return null;
    const edge = edgeOf(g.location);
    const w = int(g.width);
    const h = int(g.height);
    const sw = int(g.screen.width);
    const sh = int(g.screen.height);
    if (edge === "" || w <= 0 || h <= 0 || sw <= 0 || sh <= 0)
        return null;
    const across = edge === "top" || edge === "bottom" ? h : w;
    const t = int(g.thickness);
    return {
        screen: String(g.screenName || ""),
        screenX: int(g.screen.x),
        screenY: int(g.screen.y),
        screenWidth: sw,
        screenHeight: sh,
        x: int(g.global.x) - int(g.screen.x),
        y: int(g.global.y) - int(g.screen.y),
        width: w,
        height: h,
        thickness: t > 0 ? t : across,
        edge: edge,
        floating: g.floating === true
    };
}

/** A stable text form of an anchor, to send only what changed. */
export function key(a) {
    return a ? JSON.stringify(a) : "";
}

function unwrap(v) {
    // the D-Bus module may hand numbers over wrapped as {value: n}
    return v && typeof v === "object" && "value" in v ? v.value : v;
}

/**
 * The width the widget keeps free: the island's width at rest as the host reports it
 * (RestWidth), at least `min`; `fallback` while the island is not running or reports nothing.
 */
export function restWidth(properties, fallback, min) {
    const w = int(unwrap(properties ? properties.RestWidth : 0));
    return w > 0 ? Math.max(int(min), w) : int(fallback);
}

export function flag(properties, name) {
    return unwrap(properties ? properties[name] : false) === true;
}
