// SPDX-License-Identifier: GPL-3.0-or-later
//
// KDE Connect: parsing of what the daemon says on the bus and the phone battery
// rules. Pure functions; KdeConnectCore.qml turns the results into activities.
//
// The daemon (org.kde.kdeconnect) keeps each paired device at /modules/kdeconnect/devices/<id>
// with its plugins below it (.../telephony, .../battery, .../findmyphone, .../share).

export const DEVICES_PATH = "/modules/kdeconnect/devices/";
export const PLUGINS = {
    telephony: "kdeconnect_telephony",
    battery: "kdeconnect_battery",
    findmyphone: "kdeconnect_findmyphone",
    share: "kdeconnect_share"
};
// Events of the telephony plugin's callReceived(event, number, contactName).
export const RINGING = "callReceived";
export const MISSED = "missedCall";
// How long a ringing call stays without news (the daemon does not say when it stops).
export const RING_TIMEOUT_S = 60;
// How long a received file stays offered.
export const FILE_TIMEOUT_S = 30;
// The low-battery warning re-arms this many points above the level, or when charging starts.
export const REARM_POINTS = 2;

const ID_RE = /^[A-Za-z0-9_]{1,128}$/;
const PATH_RE = /^\/modules\/kdeconnect\/devices\/([A-Za-z0-9_]{1,128})(?:\/([a-z]{1,32}))?$/;
const ICON_RE = /^[A-Za-z0-9._-]{1,128}$/;

export function validDeviceId(id) {
    return typeof id === "string" && ID_RE.test(id);
}

export function devicePath(id) {
    return DEVICES_PATH + id;
}

// "/modules/kdeconnect/devices/<id>[/<plugin>]" → {id, plugin} ("" without a plugin), or null.
export function parsePath(path) {
    const m = PATH_RE.exec(String(path || ""));
    return m ? { id: m[1], plugin: m[2] || "" } : null;
}

function text(v, max) {
    return typeof v === "string" ? v.replace(/[\u0000-\u001f\u007f\s]+/g, " ").trim().substring(0, max) : "";
}

// Properties of org.kde.kdeconnect.device (GetAll) → what the source keeps of a device.
export function readDevice(props) {
    const p = props || {};
    const icon = text(p.iconName, 128);
    return {
        name: text(p.name, 64),
        type: text(p.type, 32),
        icon: ICON_RE.test(icon) ? icon : "",
        reachable: p.isReachable === true,
        paired: p.isPaired === true || Number(p.pairState) === 3
    };
}

// loadedPlugins() → which of the plugins the source uses are on for the device.
export function readPlugins(list) {
    const names = [];
    const n = list && typeof list.length === "number" ? Math.min(list.length, 256) : 0;
    for (let i = 0; i < n; i++)
        if (typeof list[i] === "string") names.push(list[i]);
    return {
        telephony: names.indexOf(PLUGINS.telephony) >= 0,
        battery: names.indexOf(PLUGINS.battery) >= 0,
        findmyphone: names.indexOf(PLUGINS.findmyphone) >= 0,
        share: names.indexOf(PLUGINS.share) >= 0
    };
}

// callReceived arguments → {event: "ringing"|"missed", who, number}, or null for anything else.
// The daemon puts the number into contactName when the contact is unknown.
export function readCall(event, number, contact) {
    const kind = event === RINGING ? "ringing" : event === MISSED ? "missed" : "";
    if (kind === "")
        return null;
    const n = text(number, 40);
    const c = text(contact, 80);
    return { event: kind, who: c !== "" ? c : n, number: n };
}

// The call notification's actions [key, label, ...] → the key of its first button ("" if none).
// KNotification numbers its buttons; "default" is the body click.
export function muteKey(actions) {
    const a = actions || [];
    for (let i = 0; i + 1 < a.length; i += 2) {
        const key = String(a[i]);
        if (key !== "" && key !== "default" && key.length <= 64)
            return key;
    }
    return "";
}

// shareReceived(url) → {kind: "file", target} for a local file (URL or absolute path), or null:
// links are opened by the daemon itself and are not shown.
export function readShare(url) {
    const s = typeof url === "string" ? url.trim() : "";
    if (s === "" || s.length > 4096)
        return null;
    if (s.indexOf("file://") === 0 || s.charAt(0) === "/")
        return { kind: "file", target: s };
    return null;
}

// ---- phone battery ----------------------------------------------------------------------

export function initialBattery() {
    return { known: false, charge: -1, charging: false, lowFired: false, fullFired: false };
}

// One reading (refreshed(isCharging, charge) or the initial properties) → {battery, events}.
// events: {type: "low", level} when the level falls to `low` or below without charging (also the
// first reading of a device, so a phone that connects nearly empty is reported once);
// {type: "full"} when it reaches 100 % while charging (once per charge; never for the first
// reading). charge < 0 means the phone reports no battery: nothing happens.
export function battery(state, charging, charge, options) {
    const s = Object.assign(initialBattery(), state || {});
    const low = options && Number(options.low) > 0 ? Number(options.low) : 15;
    const level = Number(charge);
    const events = [];
    if (!isFinite(level) || level < 0)
        return { battery: s, events: events };
    const lvl = Math.min(100, Math.round(level));
    const plugged = charging === true;
    const first = !s.known;

    if (plugged || lvl >= low + REARM_POINTS)
        s.lowFired = false;
    if (!plugged && lvl <= low && !s.lowFired) {
        s.lowFired = true;
        events.push({ type: "low", level: lvl });
    }
    if (!plugged)
        s.fullFired = false;
    if (plugged && lvl >= 100 && !s.fullFired) {
        s.fullFired = true;
        if (!first)
            events.push({ type: "full", level: lvl });
    }
    s.known = true;
    s.charge = lvl;
    s.charging = plugged;
    return { battery: s, events: events };
}
