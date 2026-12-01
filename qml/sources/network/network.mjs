// SPDX-License-Identifier: GPL-3.0-or-later
//
// Network: NetworkManager's state turned into events, as pure functions over
// snapshots of its D-Bus objects. No Qt imports, no clock: time is an argument.
//
//   let s = Net.initialState();
//   let r = Net.update(s, snapshot, now, options);   // r.state, r.events, r.status, r.wakeAt
//   r = Net.tick(r.state, now, options);             // once `wakeAt` (Unix ms, 0 = none) has come
//
// snapshot (built by NetworkCore.qml from the bus):
//   present       NetworkManager owns its name and the manager's properties arrived
//   manager       the properties of /org/freedesktop/NetworkManager (State, Connectivity,
//                 WirelessEnabled, WirelessHardwareEnabled, WwanEnabled, RadioFlags,
//                 NetworkingEnabled, ActiveConnections, PrimaryConnection, ConnectivityCheckUri)
//   connections   {path: {known, Id, Uuid, Type, State, StateFlags, reason, apState, ssid,
//                 strength, carrier, speed}} for the paths in ActiveConnections; `known` once
//                 the object's properties arrived, `reason` from its StateChanged signal,
//                 `apState` "pending" while the access point of a Wi-Fi connection is read
//
// Rules: what is there when the source starts (or when NetworkManager comes back) is taken
// silently, except that a connection without internet shows its ongoing activity at once.
// Losses wait LOSS_SETTLE ms and are dropped when the cause is already told otherwise (radio
// off, airplane mode, switching to another network, sleep) or the same network is back.
// Radio switches settle RADIO_SETTLE ms, so airplane mode (two switches) is one event.
// "No internet" waits INTERNET_GRACE ms, so a check that is still running does not flash.
// Connections NetworkManager did not make itself (flag external: container bridges, tunnels
// of other tools) and other types (bridges, loopback, mobile) are ignored.

// org.freedesktop.NetworkManager State
export const NM_STATE = {
    unknown: 0, asleep: 10, disconnected: 20, disconnecting: 30, connecting: 40,
    connectedLocal: 50, connectedSite: 60, connectedGlobal: 70
};
// Connectivity
export const CONNECTIVITY = { unknown: 0, none: 1, portal: 2, limited: 3, full: 4 };
// org.freedesktop.NetworkManager.Connection.Active State
export const AC_STATE = { unknown: 0, activating: 1, activated: 2, deactivating: 3, deactivated: 4 };
// NM_ACTIVATION_STATE_FLAG_EXTERNAL: not activated by NetworkManager
export const AC_FLAG_EXTERNAL = 0x80;
// RadioFlags (NetworkManager 1.38 and later)
export const RADIO_WLAN = 0x1;
export const RADIO_WWAN = 0x2;
// NMActiveConnectionStateReason
export const AC_REASON = {
    unknown: 0, none: 1, userDisconnected: 2, deviceDisconnected: 3, serviceStopped: 4,
    ipConfigInvalid: 5, connectTimeout: 6, serviceStartTimeout: 7, serviceStartFailed: 8,
    noSecrets: 9, loginFailed: 10, connectionRemoved: 11, dependencyFailed: 12,
    deviceRealizeFailed: 13, deviceRemoved: 14
};

export const LOSS_SETTLE = 800;
export const RADIO_SETTLE = 400;
export const INTERNET_GRACE = 5000;
// After NetworkManager wakes up, reconnecting what was there before sleep is not news.
export const QUIET_AFTER_WAKE = 60000;
// A loss this recent counts as "there before sleep" (the order of sleep signals varies).
export const LOST_MEMORY = 15000;

export const NO_INTERNET_MODES = ["activity", "flash", "off"];

function num(v, fallback) {
    const n = Number(v);
    return v !== null && v !== undefined && v !== "" && isFinite(n) ? n : fallback;
}

function str(v) {
    return typeof v === "string" ? v : "";
}

function list(v) {
    if (!v || typeof v === "string" || typeof v.length !== "number")
        return [];
    const out = [];
    for (let i = 0; i < v.length; i++) {
        if (typeof v[i] === "string" && v[i] !== "" && v[i] !== "/")
            out.push(v[i]);
    }
    return out;
}

// The kind of an active connection by its NetworkManager type; "" = not ours.
export function kindOf(type) {
    switch (type) {
    case "802-11-wireless":
        return "wifi";
    case "802-3-ethernet":
        return "wired";
    case "vpn":
    case "wireguard":
        return "vpn";
    default:
        return "";
    }
}

// Options with defaults (settings sources.network.*).
export function optionsOf(o) {
    const v = o || {};
    return {
        wifi: v.wifi !== false,
        wired: v.wired !== false,
        vpn: v.vpn !== false,
        airplane: v.airplane !== false,
        noInternet: NO_INTERNET_MODES.indexOf(v.noInternet) >= 0 ? v.noInternet : "activity"
    };
}

// SSID bytes (ArrayBuffer, typed array, array of numbers or a string) as text. Valid UTF-8 is
// decoded; anything else is read as Latin-1. Control characters become spaces.
export function decodeSsid(v) {
    let bytes = [];
    if (typeof v === "string") {
        return clean(v);
    } else if (v && typeof v.byteLength === "number" && typeof v.length !== "number") {
        bytes = Array.prototype.slice.call(new Uint8Array(v));
    } else if (v && typeof v.length === "number") {
        for (let i = 0; i < v.length; i++) bytes.push(num(v[i], 0) & 0xff);
    } else {
        return "";
    }
    bytes = bytes.slice(0, 32);
    const utf8 = decodeUtf8(bytes);
    if (utf8 !== null)
        return clean(utf8);
    let out = "";
    for (let i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
    return clean(out);
}

function clean(s) {
    // eslint-disable-next-line no-control-regex
    return s.replace(/[\u0000-\u001f\u007f-\u009f]/g, " ").trim();
}

function decodeUtf8(b) {
    let out = "";
    let i = 0;
    while (i < b.length) {
        const c = b[i];
        if (c < 0x80) {
            out += String.fromCharCode(c);
            i += 1;
            continue;
        }
        let n = 0;
        let cp = 0;
        if (c >= 0xc2 && c < 0xe0) { cp = c & 0x1f; n = 1; }
        else if (c >= 0xe0 && c < 0xf0) { cp = c & 0x0f; n = 2; }
        else if (c >= 0xf0 && c < 0xf5) { cp = c & 0x07; n = 3; }
        else return null;
        for (let k = 1; k <= n; k++) {
            const d = b[i + k];
            if (d === undefined || (d & 0xc0) !== 0x80) return null;
            cp = (cp << 6) | (d & 0x3f);
        }
        if ((n === 2 && (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff))) || (n === 3 && (cp < 0x10000 || cp > 0x10ffff)))
            return null;
        out += String.fromCodePoint(cp);
        i += n + 1;
    }
    return out;
}

// Theme icon for a signal strength 0..100 (-1 = unknown).
export function wifiIcon(strength) {
    const s = num(strength, -1);
    if (s < 0) return "network-wireless-signal-good";
    if (s >= 80) return "network-wireless-signal-excellent";
    if (s >= 55) return "network-wireless-signal-good";
    if (s >= 30) return "network-wireless-signal-ok";
    if (s >= 5) return "network-wireless-signal-weak";
    return "network-wireless-signal-none";
}

// Link speed in Mb/s as text: "100 Mb/s", "1 Gb/s", "2.5 Gb/s"; "" when unknown.
export function speedText(mbps) {
    const v = num(mbps, 0);
    if (v <= 0) return "";
    if (v >= 1000) {
        const g = Math.round(v / 100) / 10;
        return qsTr("%1 Gb/s").arg(String(g));
    }
    return qsTr("%1 Mb/s").arg(String(Math.round(v)));
}

// A http(s) URL without spaces or credentials, for the captive portal's "Sign in"; "" otherwise.
export function portalUri(v) {
    const s = str(v).trim();
    if (s.length > 512 || !/^https?:\/\/[^\s/?#@]+([/?#][^\s]*)?$/.test(s))
        return "";
    return s;
}

// Radio switches of the manager: {airplane, wifi, wlan}.
export function radiosOf(m) {
    const p = m || {};
    const wifiSw = p.WirelessEnabled !== false;
    const wifiHw = p.WirelessHardwareEnabled !== false;
    const wwanSw = p.WwanEnabled !== false;
    const flags = num(p.RadioFlags, -1);
    const wlan = flags < 0 ? true : (flags & RADIO_WLAN) !== 0;
    return {
        airplane: (!wifiSw && !wwanSw) || (wlan && !wifiHw),
        wifi: wifiSw && wifiHw,
        wlan: wlan
    };
}

export function initialState() {
    return {
        present: false,
        baseline: false,       // the first manager reading was taken (silently)
        startPaths: {},        // active connections at that reading: their first values are silent
        conns: {},             // path → tracked connection
        radios: null,          // last radiosOf()
        radioFrom: null,       // radios at the start of a settle window
        asleep: false,         // NetworkManager asleep or networking off
        preSleep: [],          // uuids connected (or just lost) when it went to sleep
        quietUntil: 0,
        lost: {},              // uuid → time of the last loss
        internet: { bad: false, shown: false, flashed: false, dismissed: false, info: null },
        pending: []            // {key, due, type, data}
    };
}

function copyState(s) {
    const c = JSON.parse(JSON.stringify(s));
    return c;
}

function schedule(s, key, due, type, data) {
    for (let i = 0; i < s.pending.length; i++) {
        if (s.pending[i].key === key) {
            s.pending[i] = { key: key, due: s.pending[i].due, type: type, data: data };
            return;
        }
    }
    s.pending.push({ key: key, due: due, type: type, data: data });
}

function cancel(s, key) {
    s.pending = s.pending.filter(function (p) { return p.key !== key; });
}

function hasPending(s, key) {
    return s.pending.some(function (p) { return p.key === key; });
}

function isFailure(reason) {
    const r = num(reason, -1);
    return r === AC_REASON.serviceStopped || r === AC_REASON.ipConfigInvalid || r === AC_REASON.connectTimeout
        || r === AC_REASON.serviceStartTimeout || r === AC_REASON.serviceStartFailed || r === AC_REASON.noSecrets
        || r === AC_REASON.loginFailed || r === AC_REASON.dependencyFailed || r === AC_REASON.deviceRealizeFailed;
}

// Why a VPN failed, for the text: secrets, login, timeout or failed.
export function failureOf(reason) {
    const r = num(reason, -1);
    if (r === AC_REASON.noSecrets) return "secrets";
    if (r === AC_REASON.loginFailed) return "login";
    if (r === AC_REASON.connectTimeout || r === AC_REASON.serviceStartTimeout) return "timeout";
    return "failed";
}

function nameOf(c) {
    const ssid = str(c.ssid);
    return ssid !== "" ? ssid : str(c.Id);
}

function quietReconnect(s, uuid, now) {
    return uuid !== "" && now < s.quietUntil && s.preSleep.indexOf(uuid) >= 0;
}

function allowed(o, type) {
    switch (type) {
    case "wifiConnected": case "wifiLost": return o.wifi;
    case "wiredConnected": case "wiredLost": return o.wired;
    case "vpnConnected": case "vpnDisconnected": case "vpnFailed": return o.vpn;
    case "airplane": case "wifiRadio": return o.airplane;
    default: return true;
    }
}

function emit(events, o, e) {
    if (allowed(o, e.type))
        events.push(e);
}

function connectedEvent(e, c) {
    switch (e.kind) {
    case "wifi":
        return { type: "wifiConnected", name: e.name, uuid: e.uuid, strength: num(c.strength, -1) };
    case "wired":
        return { type: "wiredConnected", name: e.name, uuid: e.uuid, speed: num(c.speed, 0) };
    default:
        return { type: "vpnConnected", name: e.name, uuid: e.uuid };
    }
}

function lossEvent(d) {
    switch (d.kind) {
    case "wifi":
        return { type: "wifiLost", name: d.name, uuid: d.uuid, user: d.user };
    case "wired":
        return { type: "wiredLost", name: d.name, uuid: d.uuid, user: d.user, unplugged: d.unplugged };
    default:
        return { type: "vpnDisconnected", name: d.name, uuid: d.uuid, user: d.user };
    }
}

function scheduleLoss(s, e, now, unplugged) {
    if (e.uuid !== "")
        s.lost[e.uuid] = now;
    if (s.asleep)
        return;
    schedule(s, "loss:" + (e.uuid || e.path), now + LOSS_SETTLE, "loss", {
        kind: e.kind, name: e.name, uuid: e.uuid, path: e.path,
        user: num(e.reason, -1) === AC_REASON.userDisconnected,
        unplugged: !!unplugged
    });
}

function track(s, path, first) {
    let e = s.conns[path];
    if (!e) {
        e = {
            path: path, kind: "", name: "", uuid: "", state: 0, reason: -1,
            baseline: first || s.startPaths[path] === true,
            observed: false, ignored: false, everActivated: false, lossDone: false, failed: false,
            unplugged: false, carrier: null
        };
        s.conns[path] = e;
    }
    return e;
}

function observe(s, e, c, now, events, o) {
    e.state = num(c.State, 0);
    if (c.reason !== undefined && c.reason !== null)
        e.reason = num(c.reason, -1);
    e.uuid = str(c.Uuid);
    const name = nameOf(c);
    if (name !== "") e.name = name;
    if (!e.observed) {
        // "There at the start" covers a connection that is up; one still coming up is news.
        e.observed = true;
        if (e.state !== AC_STATE.activated)
            e.baseline = false;
    }

    if (e.state === AC_STATE.activated) {
        if (!e.everActivated) {
            if (e.kind === "wifi" && c.apState === "pending")
                return;                                   // the name and strength are on their way
            e.everActivated = true;
            const back = hasPending(s, "loss:" + (e.uuid || e.path));
            cancel(s, "loss:" + (e.uuid || e.path));      // the same network is back: nothing to tell
            const silent = e.baseline || s.asleep || back || quietReconnect(s, e.uuid, now);
            if (!silent)
                emit(events, o, connectedEvent(e, c));
        }
        if (e.kind === "wired") {
            const carrier = c.carrier === true ? true : (c.carrier === false ? false : null);
            if (carrier === false && !e.unplugged) {
                e.unplugged = true;                       // NetworkManager deactivates only seconds later
                scheduleLoss(s, e, now, true);
            } else if (carrier === true && e.unplugged) {
                e.unplugged = false;
                const key = "loss:" + (e.uuid || e.path);
                if (hasPending(s, key))
                    cancel(s, key);                       // plugged back before we said anything
                else if (!s.asleep)
                    emit(events, o, connectedEvent(e, c));
            }
            e.carrier = carrier;
        }
        return;
    }
    if (e.state >= AC_STATE.deactivating) {
        if (e.everActivated && !e.lossDone) {
            e.lossDone = true;
            if (!e.unplugged)
                scheduleLoss(s, e, now, false);
        } else if (!e.everActivated && e.kind === "vpn" && !e.failed && isFailure(e.reason) && !s.asleep) {
            e.failed = true;
            emit(events, o, { type: "vpnFailed", name: e.name, uuid: e.uuid, why: failureOf(e.reason) });
        }
    }
}

function gone(s, e, now, events, o) {
    if (e.ignored || e.kind === "")
        return;
    if (e.everActivated && !e.lossDone) {
        e.lossDone = true;
        if (!e.unplugged)
            scheduleLoss(s, e, now, false);
    } else if (!e.everActivated && e.kind === "vpn" && !e.failed && isFailure(e.reason) && !s.asleep) {
        e.failed = true;
        emit(events, o, { type: "vpnFailed", name: e.name, uuid: e.uuid, why: failureOf(e.reason) });
    }
}

// Is another connection of `kind` (not `uuid`) coming up or up?
function otherOfKind(s, kind, uuid) {
    for (const path of Object.keys(s.conns)) {
        const e = s.conns[path];
        if (e.ignored || e.kind !== kind || e.lossDone || (uuid !== "" && e.uuid === uuid))
            continue;
        if (e.state === AC_STATE.activating || e.state === AC_STATE.activated)
            return true;
    }
    return false;
}

function release(s, now, events, o) {
    const due = s.pending.filter(function (p) { return p.due <= now; });
    if (due.length === 0)
        return;
    s.pending = s.pending.filter(function (p) { return p.due > now; });
    due.sort(function (a, b) { return a.due - b.due; });
    for (const p of due) {
        if (p.type === "radio") {
            const from = s.radioFrom;
            const to = s.radios;
            s.radioFrom = null;
            if (!from || !to)
                continue;
            if (from.airplane !== to.airplane)
                emit(events, o, { type: "airplane", on: to.airplane });
            else if (!to.airplane && from.wifi !== to.wifi && to.wlan)
                emit(events, o, { type: "wifiRadio", on: to.wifi });
        } else if (p.type === "loss") {
            const d = p.data;
            if (s.asleep)
                continue;
            if (d.kind === "wifi" && (!s.radios || !s.radios.wifi || s.radios.airplane || s.radioFrom))
                continue;                                 // told as "Wi-Fi off" / airplane mode
            if (d.kind === "wired" && d.unplugged) {
                emit(events, o, lossEvent(d));
                continue;
            }
            if (d.kind !== "vpn" && otherOfKind(s, d.kind, d.uuid))
                continue;                                 // switching to another network
            emit(events, o, lossEvent(d));
        } else if (p.type === "internet") {
            if (s.internet.bad && !s.internet.shown && !s.internet.flashed && !s.internet.dismissed)
                startInternet(s, events, o);
        }
    }
}

function startInternet(s, events, o) {
    if (o.noInternet === "activity")
        s.internet.shown = true;
    else
        s.internet.flashed = true;
    events.push(Object.assign({ type: "noInternet", mode: o.noInternet, update: false }, s.internet.info));
}

function evaluateInternet(s, m, now, events, o, first) {
    const conn = num(m.Connectivity, 0);
    const connected = num(m.State, 0) >= NM_STATE.connectedLocal && !s.asleep;
    const bad = connected && (conn === CONNECTIVITY.portal || conn === CONNECTIVITY.limited) && o.noInternet !== "off";
    const primary = s.conns[str(m.PrimaryConnection)];
    const info = {
        portal: conn === CONNECTIVITY.portal,
        name: primary && !primary.ignored ? primary.name : "",
        kind: primary && !primary.ignored ? primary.kind : "",
        uri: conn === CONNECTIVITY.portal ? portalUri(m.ConnectivityCheckUri) : ""
    };
    const it = s.internet;
    if (!bad) {
        cancel(s, "internet");
        if (it.shown)
            events.push({ type: "internetEnd", restored: connected && conn === CONNECTIVITY.full });
        s.internet = { bad: false, shown: false, flashed: false, dismissed: false, info: null };
        return;
    }
    const changed = !it.info || it.info.portal !== info.portal || it.info.name !== info.name || it.info.uri !== info.uri;
    it.bad = true;
    it.info = info;
    if (it.shown) {
        if (o.noInternet !== "activity") {
            it.shown = false;
            it.flashed = true;
            events.push({ type: "internetEnd", restored: false });
        } else if (changed) {
            events.push(Object.assign({ type: "noInternet", mode: "activity", update: true }, info));
        }
        return;
    }
    if (it.dismissed || it.flashed || hasPending(s, "internet"))
        return;
    if (first) {
        // Start-up: an ongoing state shows at once; a flash would be news from the past.
        if (o.noInternet === "activity")
            startInternet(s, events, o);
        else
            it.flashed = true;
        return;
    }
    schedule(s, "internet", now + INTERNET_GRACE, "internet", null);
}

// What the status cluster may show: {airplane, vpn, wifi, wired, internet}.
export function statusOf(s) {
    if (!s.present || !s.baseline)
        return null;
    let vpn = false;
    let wifi = false;
    let wired = false;
    for (const path of Object.keys(s.conns)) {
        const e = s.conns[path];
        if (e.ignored || !e.everActivated || e.lossDone || e.state !== AC_STATE.activated)
            continue;
        if (e.kind === "vpn") vpn = true;
        if (e.kind === "wifi") wifi = true;
        if (e.kind === "wired" && !e.unplugged) wired = true;
    }
    return {
        airplane: !!(s.radios && s.radios.airplane),
        vpn: vpn,
        wifi: wifi,
        wired: wired,
        limited: s.internet.bad === true
    };
}

function wakeOf(s) {
    let at = 0;
    for (const p of s.pending) {
        if (at === 0 || p.due < at) at = p.due;
    }
    return at;
}

function result(s, events) {
    return { state: s, events: events, status: statusOf(s), wakeAt: wakeOf(s) };
}

// The user closed the ongoing "no internet" activity (or it went away for another reason):
// it stays hidden until the internet is back or the connection changes.
export function internetClosed(prev) {
    const s = copyState(prev);
    if (s.internet.shown) {
        s.internet.shown = false;
        s.internet.dismissed = true;
    }
    return s;
}

// snapshot: see the top of the file. Returns {state, events, status, wakeAt}. Events:
//   {type: "wifiConnected", name, uuid, strength}      strength 0..100, -1 unknown
//   {type: "wifiLost", name, uuid, user}               user: disconnected on purpose
//   {type: "wiredConnected", name, uuid, speed}        speed in Mb/s, 0 unknown
//   {type: "wiredLost", name, uuid, user, unplugged}
//   {type: "vpnConnected" | "vpnDisconnected", name, uuid[, user]}
//   {type: "vpnFailed", name, uuid, why}               why: secrets, login, timeout, failed
//   {type: "airplane", on} | {type: "wifiRadio", on}
//   {type: "noInternet", mode, update, portal, name, kind, uri}   start or update
//   {type: "internetEnd", restored}                    end the ongoing activity
export function update(prev, snapshot, now, options) {
    const o = optionsOf(options);
    const snap = snapshot || {};
    const events = [];
    const m = snap.manager || null;

    if (!snap.present || !m || m.State === undefined) {
        if (prev.internet && prev.internet.shown)
            events.push({ type: "internetEnd", restored: false });
        if (!snap.present) {
            return result(initialState(), events);
        }
        const keep = copyState(prev);
        keep.internet = initialState().internet;
        keep.pending = keep.pending.filter(function (p) { return p.type !== "internet"; });
        return result(keep, events);
    }

    const s = copyState(prev);
    s.present = true;
    const first = !s.baseline;
    const listed = list(m.ActiveConnections);
    if (first) {
        s.baseline = true;
        s.startPaths = {};
        for (const p of listed) s.startPaths[p] = true;
        s.radios = radiosOf(m);
    }

    // Sleep (suspend) or networking switched off: losses then are not news, nor is the
    // reconnection afterwards.
    const asleep = num(m.State, 0) === NM_STATE.asleep || m.NetworkingEnabled === false;
    if (asleep && !s.asleep) {
        s.asleep = true;
        const keep = [];
        for (const path of Object.keys(s.conns)) {
            const e = s.conns[path];
            if (!e.ignored && e.everActivated && e.uuid !== "") keep.push(e.uuid);
        }
        for (const uuid of Object.keys(s.lost)) {
            if (now - s.lost[uuid] <= LOST_MEMORY && keep.indexOf(uuid) < 0) keep.push(uuid);
        }
        s.preSleep = keep;
        s.pending = s.pending.filter(function (p) { return p.type !== "loss"; });
    } else if (!asleep && s.asleep) {
        s.asleep = false;
        s.quietUntil = now + QUIET_AFTER_WAKE;
    }

    // Radios.
    const radios = radiosOf(m);
    if (!first && JSON.stringify(radios) !== JSON.stringify(s.radios)) {
        if (!s.radioFrom)
            s.radioFrom = s.radios;
        s.radios = radios;
        cancel(s, "radio");
        schedule(s, "radio", now + RADIO_SETTLE, "radio", null);
    }

    // Active connections.
    const conns = snap.connections || {};
    const seen = {};
    for (const path of listed) {
        seen[path] = true;
        const e = track(s, path, first);
        const c = conns[path];
        if (!c || !c.known || e.ignored)
            continue;
        const kind = kindOf(c.Type);
        if (kind === "" || (num(c.StateFlags, 0) & AC_FLAG_EXTERNAL) !== 0) {
            e.ignored = true;
            continue;
        }
        e.kind = kind;
        observe(s, e, c, now, events, o);
    }
    for (const path of Object.keys(s.conns)) {
        if (seen[path])
            continue;
        const e = s.conns[path];
        delete s.conns[path];
        gone(s, e, now, events, o);
    }
    // Paths of the first reading count as "there before" only until they are gone.
    for (const p of Object.keys(s.startPaths)) {
        if (!seen[p]) delete s.startPaths[p];
    }
    for (const uuid of Object.keys(s.lost)) {
        if (now - s.lost[uuid] > LOST_MEMORY) delete s.lost[uuid];
    }

    evaluateInternet(s, m, now, events, o, first);
    release(s, now, events, o);
    return result(s, events);
}

// Releases what has settled (call at `wakeAt`). Returns {state, events, status, wakeAt}.
export function tick(prev, now, options) {
    const o = optionsOf(options);
    const s = copyState(prev);
    const events = [];
    release(s, now, events, o);
    return result(s, events);
}
