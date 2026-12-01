// SPDX-License-Identifier: GPL-3.0-or-later
//
// Displays: the rules as pure functions over lists of screens as QML reports them
// (Qt.application.screens: name, manufacturer, model, serialNumber). No Qt imports, no clock.
//
//   const before = Display.snapshot(Qt.application.screens);
//   ... screens change, the burst settles ...
//   const r = Display.diff(before, Display.snapshot(Qt.application.screens), options);
//   // r.added, r.removed: screens {key, name, manufacturer, model, serial, internal, label}
//
// A screen is identified by its connector name together with the monitor's serial number and
// model, so a different monitor on the same connector counts as a change. Built-in panels
// (connectors eDP, LVDS, DSI) come and go with the lid and are left out unless
// `builtIn` is on.

const INTERNAL_RE = /^(eDP|LVDS|DSI)(-|$)/i;

function str(v) {
    return typeof v === "string" ? v.trim() : "";
}

export function isInternal(name) {
    return INTERNAL_RE.test(str(name));
}

// The name to show: the model ("DELL U2720Q"), else the manufacturer, else the connector.
export function labelOf(screen) {
    return str(screen.model) || str(screen.manufacturer) || str(screen.name);
}

export function screenOf(s) {
    const name = str(s ? s.name : "");
    const out = {
        name: name,
        manufacturer: str(s ? s.manufacturer : ""),
        model: str(s ? s.model : ""),
        serial: str(s ? s.serialNumber : ""),
        internal: isInternal(name)
    };
    out.key = out.name + "\n" + out.serial + "\n" + out.model;
    out.label = labelOf(out);
    return out;
}

// Normalised, sorted copy of a list of screens (array or array-like).
export function snapshot(screens) {
    const out = [];
    const n = screens && typeof screens.length === "number" ? screens.length : 0;
    for (let i = 0; i < n; i++) {
        const s = screenOf(screens[i]);
        if (s.name !== "" || s.model !== "")
            out.push(s);
    }
    out.sort((a, b) => (a.key < b.key ? -1 : (a.key > b.key ? 1 : 0)));
    return out;
}

export function optionsOf(sourceSettings) {
    const s = sourceSettings || {};
    return { builtIn: s.builtIn === true };
}

// {added, removed} between two snapshots.
export function diff(before, after, options) {
    const o = options || {};
    const keep = s => o.builtIn === true || !s.internal;
    const had = {};
    const has = {};
    for (const s of before || [])
        had[s.key] = s;
    for (const s of after || [])
        has[s.key] = s;
    const added = (after || []).filter(s => !had[s.key] && keep(s));
    const removed = (before || []).filter(s => !has[s.key] && keep(s));
    return { added: added, removed: removed };
}
