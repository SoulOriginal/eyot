// SPDX-License-Identifier: GPL-3.0-or-later
//
// Plasma Vault: the kded module's VaultInfo records turned into "which vaults are
// open" and into open/close events. Pure functions.
//
// VaultInfo on the bus is the structure (sssqsasb): name, device (the encrypted directory, the
// vault's key), mount point, status, message, activities, offline-only. The host hands structures
// to QML as lists.

export const OPENED = 1;
export const MAX_VAULTS = 64;
const MAX_TEXT = 512;

function text(v) {
    return typeof v === "string" ? v.slice(0, MAX_TEXT) : "";
}

// A list as a plain array, or null. Lists that come with a D-Bus signal (QVariantList) reach QML
// as array-like sequences for which Array.isArray() is false.
function asArray(v) {
    if (Array.isArray(v))
        return v;
    if (v !== null && typeof v === "object" && typeof v.length === "number")
        return Array.prototype.slice.call(v);
    return null;
}

// One VaultInfo (a list, or an object with the same names) → {device, name, mountPoint, status,
// message, open} or null when it has no device.
export function readInfo(raw) {
    if (!raw || typeof raw !== "object")
        return null;
    const a = asArray(raw) || [raw.name, raw.device, raw.mountPoint, raw.status, raw.message];
    const device = text(a[1]);
    if (device === "")
        return null;
    const status = Number(a[3]);
    const base = device.replace(/\/+$/, "").split("/").pop().replace(/\.enc$/, "");
    const name = text(a[0]).trim() || base || device;
    return {
        device: device,
        name: name,
        mountPoint: text(a[2]),
        status: isFinite(status) ? status : 0,
        message: text(a[4]),
        open: status === OPENED
    };
}

// availableDevices() reply → map device → info (at most MAX_VAULTS).
export function readAll(list) {
    const out = {};
    const items = asArray(list) || [];
    for (let i = 0; i < items.length && Object.keys(out).length < MAX_VAULTS; i++) {
        const v = readInfo(items[i]);
        if (v)
            out[v.device] = v;
    }
    return out;
}

// What one change means: "opened", "closed" or "" (no change of the open state).
export function transition(before, after) {
    const was = !!before && before.open;
    const is = !!after && after.open;
    return was === is ? "" : (is ? "opened" : "closed");
}

// The open vaults, by name.
export function openVaults(map) {
    return Object.keys(map || {}).map(k => map[k]).filter(v => v.open)
           .sort((x, y) => x.name.localeCompare(y.name) || x.device.localeCompare(y.device));
}

// Signature of what the ongoing card shows (to skip updates that change nothing).
export function signature(list) {
    return list.map(v => v.device + "\u0001" + v.name + "\u0001" + v.mountPoint).join("\u0002");
}
