// SPDX-License-Identifier: GPL-3.0-or-later
//
// Bluetooth devices: the rules as pure functions over BlueZ's objects (Adapter1,
// Device1, Battery1 as an ObjectManagerWatch reports them). No Qt imports, no clock.
//
//   let s = Bluetooth.initialState();                       // nothing known yet: changes wait
//   let r = Bluetooth.reset(objects, options);             // the whole set: silent baseline
//   r = Bluetooth.interfacesAdded(r.state, path, interfaces, options);
//   r = Bluetooth.interfacesRemoved(r.state, path, names);
//   r = Bluetooth.propertiesChanged(r.state, path, iface, changed, invalidated, options);
//   // r.events: what to show
//
// Only devices the user has paired, bonded or trusted count (not blocked ones): a phone or a
// beacon that connects for a moment to read some data is not news. Events:
//   {type: "connected", path, name, icon, battery, low}     battery −1 while unknown
//   {type: "disconnected", path, name, icon}
//   {type: "battery", path, name, icon, battery}            the level of a connected device
//                                                           became known (to complete a pop-up)
//   {type: "lowBattery", path, name, icon, battery, threshold}
// While an adapter switches off (PowerState "on-disabling", or not powered) its devices'
// disconnections are not reported one by one. A low-battery warning fires once when the level
// of a connected device falls below `lowBattery` %, and is armed again when it climbs
// REARM_POINTS above the threshold or the device connects again.

export const ADAPTER = "org.bluez.Adapter1";
export const DEVICE = "org.bluez.Device1";
export const BATTERY = "org.bluez.Battery1";
export const INTERFACES = [ADAPTER, DEVICE, BATTERY];

export const REARM_POINTS = 5;
export const DEFAULT_LOW_BATTERY = 20;
export const FALLBACK_ICON = "preferences-system-bluetooth";

const ICON_RE = /^[A-Za-z0-9._-]{1,128}$/;

export function initialState() {
    return {
        known: false,       // the first complete set arrived
        adapters: {},       // path → {powered, powerState}
        devices: {}         // path → device record (see deviceOf)
    };
}

// options: {connections, lowBattery} from settings.sources.bluetooth.
export function optionsOf(sourceSettings) {
    const s = sourceSettings || {};
    const n = Number(s.lowBattery);
    return {
        connections: s.connections !== false,
        lowBattery: s.lowBattery === undefined || s.lowBattery === null ? DEFAULT_LOW_BATTERY
                    : (isFinite(n) ? Math.max(0, Math.min(100, Math.round(n))) : DEFAULT_LOW_BATTERY)
    };
}

function str(v) {
    return typeof v === "string" ? v : "";
}

function level(v) {
    const n = Number(v);
    return v === undefined || v === null || !isFinite(n) ? -1 : Math.max(0, Math.min(100, Math.round(n)));
}

function copyState(s) {
    return {
        known: s.known,
        adapters: Object.assign({}, s.adapters),
        devices: Object.assign({}, s.devices)
    };
}

function adapterOf(props) {
    const p = props || {};
    return { powered: p.Powered !== false, powerState: str(p.PowerState) };
}

function deviceOf(path, props, prev) {
    const p = props || {};
    const old = prev || {};
    const address = str(p.Address) || old.address || "";
    const alias = str(p.Alias) || str(p.Name) || old.name || address;
    const icon = str(p.Icon);
    return {
        path: path,
        address: address,
        name: alias,
        icon: ICON_RE.test(icon) ? icon : (old.icon || FALLBACK_ICON),
        adapter: str(p.Adapter) || old.adapter || "",
        connected: p.Connected === undefined ? !!old.connected : p.Connected === true,
        paired: p.Paired === undefined ? !!old.paired : p.Paired === true,
        bonded: p.Bonded === undefined ? !!old.bonded : p.Bonded === true,
        trusted: p.Trusted === undefined ? !!old.trusted : p.Trusted === true,
        blocked: p.Blocked === undefined ? !!old.blocked : p.Blocked === true,
        battery: old.battery === undefined ? -1 : old.battery,
        lowArmed: old.lowArmed === undefined ? true : old.lowArmed
    };
}

// The device counts: known to the user and not blocked.
export function counts(d) {
    return !!d && (d.paired || d.bonded || d.trusted) && !d.blocked;
}

function live(d) {
    return counts(d) && d.connected;
}

// The adapter of the device is going down (or down): disconnections are not news.
function adapterDown(state, d) {
    const a = state.adapters[d.adapter];
    if (!a)
        return false;
    return !a.powered || a.powerState === "on-disabling" || a.powerState === "off"
           || a.powerState === "off-blocked";
}

function isLow(battery, threshold) {
    return threshold > 0 && battery >= 0 && battery < threshold;
}

// Compares a device before and after a change and adds the events.
function transition(state, before, after, options, events) {
    const was = live(before);
    const now = live(after);
    if (!was && now) {
        // A new connection re-arms the warning; a low level at the moment of connecting is part
        // of the connection pop-up.
        const low = isLow(after.battery, options.lowBattery);
        after.lowArmed = !low;
        if (options.connections)
            events.push({ type: "connected", path: after.path, name: after.name, icon: after.icon,
                          battery: after.battery, low: low });
        else if (low)
            events.push({ type: "lowBattery", path: after.path, name: after.name, icon: after.icon,
                          battery: after.battery, threshold: options.lowBattery });
        return;
    }
    if (was && !now) {
        if (options.connections && after.connected === false && !adapterDown(state, after))
            events.push({ type: "disconnected", path: after.path, name: after.name, icon: after.icon });
        return;
    }
    if (!now)
        return;
    // Connected before and after: the battery.
    if (after.battery >= 0 && options.lowBattery > 0
            && !after.lowArmed && after.battery >= options.lowBattery + REARM_POINTS)
        after.lowArmed = true;
    if (before.battery < 0 && after.battery >= 0)
        events.push({ type: "battery", path: after.path, name: after.name, icon: after.icon,
                      battery: after.battery });
    if (after.lowArmed && isLow(after.battery, options.lowBattery)
            && (before.battery < 0 || before.battery !== after.battery)) {
        after.lowArmed = false;
        events.push({ type: "lowBattery", path: after.path, name: after.name, icon: after.icon,
                      battery: after.battery, threshold: options.lowBattery });
    }
}

// The whole set of objects ({path: {interface: properties}}), after start-up or when BlueZ
// (re)appears; {} when it leaves. Taken silently.
export function reset(objects, options) {
    const s = initialState();
    const o = objects || {};
    const paths = Object.keys(o).sort();
    for (const path of paths) {
        const ifaces = o[path] || {};
        if (ifaces[ADAPTER])
            s.adapters[path] = adapterOf(ifaces[ADAPTER]);
    }
    const opts = options || optionsOf({});
    for (const path of paths) {
        const ifaces = o[path] || {};
        if (!ifaces[DEVICE])
            continue;
        const d = deviceOf(path, ifaces[DEVICE], null);
        if (ifaces[BATTERY])
            d.battery = level(ifaces[BATTERY].Percentage);
        // A device that is already low when the island starts has been low for a while.
        d.lowArmed = !(live(d) && isLow(d.battery, opts.lowBattery));
        s.devices[path] = d;
    }
    s.known = true;
    return { state: s, events: [] };
}

export function interfacesAdded(prev, path, interfaces, options) {
    const opts = options || optionsOf({});
    const ifaces = interfaces || {};
    const events = [];
    if (!prev.known)
        return { state: prev, events: events };
    const s = copyState(prev);
    if (ifaces[ADAPTER])
        s.adapters[path] = adapterOf(ifaces[ADAPTER]);
    const before = s.devices[path] || null;
    if (ifaces[DEVICE] || (before && ifaces[BATTERY])) {
        const after = deviceOf(path, ifaces[DEVICE] || {}, before);
        if (ifaces[BATTERY])
            after.battery = level(ifaces[BATTERY].Percentage);
        s.devices[path] = after;
        transition(s, before || { battery: -1 }, after, opts, events);
    }
    return { state: s, events: events };
}

export function interfacesRemoved(prev, path, names) {
    const list = Array.prototype.slice.call(names || []);
    if (!prev.known)
        return { state: prev, events: [] };
    const s = copyState(prev);
    if (list.indexOf(ADAPTER) >= 0)
        delete s.adapters[path];
    const d = s.devices[path];
    if (d && list.indexOf(DEVICE) >= 0) {
        // The device object goes away (forgotten, or its adapter was removed): no pop-up.
        delete s.devices[path];
    } else if (d && list.indexOf(BATTERY) >= 0) {
        s.devices[path] = Object.assign({}, d, { battery: -1 });
    }
    return { state: s, events: [] };
}

export function propertiesChanged(prev, path, iface, changed, invalidated, options) {
    const opts = options || optionsOf({});
    const events = [];
    if (!prev.known)
        return { state: prev, events: events };
    const s = copyState(prev);
    const c = changed || {};
    if (iface === ADAPTER) {
        const a = Object.assign({}, s.adapters[path] || adapterOf({}));
        if (c.Powered !== undefined)
            a.powered = c.Powered === true;
        if (c.PowerState !== undefined)
            a.powerState = str(c.PowerState);
        s.adapters[path] = a;
        return { state: s, events: events };
    }
    const before = s.devices[path];
    if (!before)
        return { state: s, events: events };
    let after;
    if (iface === DEVICE) {
        after = deviceOf(path, c, before);
    } else if (iface === BATTERY) {
        after = Object.assign({}, before);
        if (c.Percentage !== undefined)
            after.battery = level(c.Percentage);
        else if (Array.prototype.indexOf.call(invalidated || [], "Percentage") >= 0)
            after.battery = -1;
    } else {
        return { state: s, events: events };
    }
    s.devices[path] = after;
    transition(s, before, after, opts, events);
    return { state: s, events: events };
}

// Devices connected now, for the status of the source (Diagnostics).
export function connectedDevices(state) {
    const out = [];
    for (const path of Object.keys(state.devices).sort()) {
        const d = state.devices[path];
        if (live(d))
            out.push({ path: path, name: d.name, battery: d.battery });
    }
    return out;
}
