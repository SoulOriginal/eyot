// SPDX-License-Identifier: GPL-3.0-or-later
//
// Removable drives: the rules as pure functions over UDisks2's objects (Drive,
// Block, Filesystem, Encrypted as an ObjectManagerWatch reports them, byte arrays as text).
// No Qt imports, no clock.
//
//   const now = Drives.summarize(objects);        // {drivePath: summary} of removable drives
//   const events = Drives.diff(before, now);      // what changed for the user
//   const steps = Drives.ejectPlan(now[path]);    // the calls that make it safe to unplug
//
// A drive counts when UDisks2 calls it removable (USB, memory cards, optical drives, drives with
// removable media), it has media, and not all of its block devices are hidden (HintIgnore).
// Blocks belong to a drive through Block.Drive, unlocked encrypted volumes through
// Block.CryptoBackingDevice. Events:
//   {type: "connected", drive}      a drive (or media) arrived
//   {type: "mounted", drive}        its first file system was mounted (by anyone)
//   {type: "unmounted", drive}      the last mount went away
//   {type: "changed", drive}        name, size or mount points changed otherwise
//   {type: "removed", path}         the drive or its media is gone

export const DRIVE = "org.freedesktop.UDisks2.Drive";
export const BLOCK = "org.freedesktop.UDisks2.Block";
export const FILESYSTEM = "org.freedesktop.UDisks2.Filesystem";
export const ENCRYPTED = "org.freedesktop.UDisks2.Encrypted";
export const INTERFACES = [DRIVE, BLOCK, FILESYSTEM, ENCRYPTED];

// How long the activity of a drive stays without news (s), unless the user set
// sources.drives.timeout.
export const SHOW_FOR = 10;

function str(v) {
    return typeof v === "string" ? v : "";
}

function num(v) {
    const n = Number(v);
    return isFinite(n) && n >= 0 ? n : 0;
}

function path(v) {
    const s = str(v);
    return s === "/" ? "" : s;
}

function list(v) {
    if (v === undefined || v === null || typeof v === "string" || typeof v.length !== "number")
        return [];
    const out = [];
    for (let i = 0; i < v.length; i++) {
        const s = str(v[i]);
        if (s !== "")
            out.push(s);
    }
    return out;
}

// The drive a block device belongs to ("" if none), following unlocked encrypted volumes to
// the device that holds them.
export function driveOfBlock(objects, blockPath) {
    let p = blockPath;
    for (let depth = 0; depth < 4 && p !== ""; depth++) {
        const o = objects[p];
        const b = o ? o[BLOCK] : null;
        if (!b)
            return "";
        const d = path(b.Drive);
        if (d !== "")
            return d;
        p = path(b.CryptoBackingDevice);
    }
    return "";
}

function iconOf(d) {
    const media = str(d.Media);
    if (d.Optical === true || media.indexOf("optical") === 0)
        return "media-optical";
    if (str(d.ConnectionBus) === "sdio" || media.indexOf("flash_sd") === 0 || media.indexOf("flash_mmc") === 0)
        return "media-flash-sd-mmc";
    if (str(d.ConnectionBus) === "usb")
        return "drive-removable-media-usb";
    return "drive-removable-media";
}

// {drivePath: summary} of the drives that count:
//   {path, vendor, model, label, size, bus, optical, icon, canPowerOff, ejectable,
//    filesystems: [{path, mountPoints, label, mountable}], encrypted: [{path, unlocked}],
//    mountPoints: [...]}
export function summarize(objects) {
    const o = objects || {};
    const paths = Object.keys(o).sort();
    const blocksOf = {};
    for (const p of paths) {
        if (!o[p][BLOCK])
            continue;
        const d = driveOfBlock(o, p);
        if (d === "")
            continue;
        (blocksOf[d] = blocksOf[d] || []).push(p);
    }
    const out = {};
    for (const p of paths) {
        const d = o[p][DRIVE];
        if (!d || d.Removable !== true)
            continue;
        if (d.MediaRemovable === true && d.MediaAvailable === false)
            continue;                                  // a reader or drive without media
        const blocks = blocksOf[p] || [];
        if (blocks.length > 0 && blocks.every(b => o[b][BLOCK].HintIgnore === true))
            continue;
        const filesystems = [];
        const encrypted = [];
        let label = "";
        for (const b of blocks) {
            const block = o[b][BLOCK];
            if (o[b][FILESYSTEM] && block.HintIgnore !== true) {
                const mountPoints = list(o[b][FILESYSTEM].MountPoints);
                filesystems.push({
                    path: b,
                    mountPoints: mountPoints,
                    label: str(block.IdLabel),
                    mountable: mountPoints.length === 0 && str(block.IdUsage) === "filesystem"
                });
                if (label === "" && str(block.IdLabel) !== "")
                    label = str(block.IdLabel);
            }
            if (o[b][ENCRYPTED])
                encrypted.push({ path: b, unlocked: path(o[b][ENCRYPTED].CleartextDevice) !== "" });
        }
        const mountPoints = [];
        for (const f of filesystems)
            for (const m of f.mountPoints)
                mountPoints.push(m);
        mountPoints.sort();
        out[p] = {
            path: p,
            vendor: str(d.Vendor).trim(),
            model: str(d.Model).trim(),
            label: label,
            size: num(d.Size),
            bus: str(d.ConnectionBus),
            optical: d.Optical === true || str(d.Media).indexOf("optical") === 0,
            icon: iconOf(d),
            canPowerOff: d.CanPowerOff === true,
            ejectable: d.Ejectable === true,
            filesystems: filesystems,
            encrypted: encrypted,
            mountPoints: mountPoints
        };
    }
    return out;
}

function same(a, b) {
    return JSON.stringify(a) === JSON.stringify(b);
}

function visible(s) {
    return { label: s.label, vendor: s.vendor, model: s.model, size: s.size, mountPoints: s.mountPoints,
             mountable: s.filesystems.some(f => f.mountable), locked: s.encrypted.some(e => !e.unlocked) };
}

export function diff(before, after) {
    const b = before || {};
    const a = after || {};
    const events = [];
    for (const p of Object.keys(a).sort()) {
        const next = a[p];
        const prev = b[p];
        if (!prev) {
            events.push({ type: "connected", drive: next });
        } else if (prev.mountPoints.length === 0 && next.mountPoints.length > 0) {
            events.push({ type: "mounted", drive: next });
        } else if (prev.mountPoints.length > 0 && next.mountPoints.length === 0) {
            events.push({ type: "unmounted", drive: next });
        } else if (!same(visible(prev), visible(next))) {
            events.push({ type: "changed", drive: next });
        }
    }
    for (const p of Object.keys(b).sort()) {
        if (!a[p])
            events.push({ type: "removed", path: p });
    }
    return events;
}

// The calls that make a drive safe to unplug, in order: unmount every mounted file system
// (those on unlocked encrypted volumes too), lock the encrypted volumes, then power the drive
// off (USB) or eject its media (optical). Each step: {method, path, interface}.
export function ejectPlan(drive) {
    const steps = [];
    if (!drive)
        return steps;
    for (const f of drive.filesystems)
        if (f.mountPoints.length > 0)
            steps.push({ method: "Unmount", path: f.path, interface: FILESYSTEM });
    for (const e of drive.encrypted)
        if (e.unlocked)
            steps.push({ method: "Lock", path: e.path, interface: ENCRYPTED });
    if (drive.canPowerOff)
        steps.push({ method: "PowerOff", path: drive.path, interface: DRIVE });
    else if (drive.ejectable)
        steps.push({ method: "Eject", path: drive.path, interface: DRIVE });
    return steps;
}

// The file system to mount for "Open": the first mountable one ("" if none).
export function mountTarget(drive) {
    if (!drive)
        return "";
    for (const f of drive.filesystems)
        if (f.mountable)
            return f.path;
    return "";
}

// What an error of a step means for the user: "busy", "cancelled", "denied", "gone" or "failed".
export function errorKind(error) {
    const e = error || {};
    const name = str(e.name);
    const message = str(e.message);
    if (name === "org.freedesktop.UDisks2.Error.DeviceBusy" || /target is busy|device is busy|in use/i.test(message))
        return "busy";
    if (name === "org.freedesktop.UDisks2.Error.NotAuthorizedDismissed" || name === "org.freedesktop.UDisks2.Error.Cancelled")
        return "cancelled";
    if (name.indexOf("org.freedesktop.UDisks2.Error.NotAuthorized") === 0)
        return "denied";
    if (name === "org.freedesktop.DBus.Error.UnknownObject" || name === "org.freedesktop.DBus.Error.UnknownMethod"
            || name === "org.freedesktop.DBus.Error.ServiceUnknown")
        return "gone";
    return "failed";
}

// A step whose error does not stop the ejection: already unmounted or locked.
export function harmless(step, error) {
    const name = str((error || {}).name);
    return name === "org.freedesktop.UDisks2.Error.NotMounted"
           || (step.method === "Lock" && name === "org.freedesktop.UDisks2.Error.NotUnlocked");
}

// Activity id of a drive: "d" + FNV-1a of its object path (stable while it is connected).
export function localIdOf(drivePath) {
    let h = 0x811c9dc5;
    const s = String(drivePath);
    for (let i = 0; i < s.length; i++) {
        h ^= s.charCodeAt(i);
        h = Math.imul(h, 0x01000193) >>> 0;
    }
    return "d" + ("0000000" + h.toString(16)).slice(-8);
}

// file:// URL of a local path, every segment percent-encoded.
export function fileUrl(localPath) {
    return "file://" + String(localPath).split("/").map(encodeURIComponent).join("/");
}

// Decimal size with one decimal place for small values, e.g. 31.9e9 → {value: "32", unit: "GB"}.
export function sizeParts(bytes) {
    const units = ["B", "kB", "MB", "GB", "TB", "PB"];
    let v = num(bytes);
    let i = 0;
    while (v >= 1000 && i < units.length - 1) {
        v /= 1000;
        i++;
    }
    const text = i === 0 || v >= 10 ? String(Math.round(v)) : (Math.round(v * 10) / 10).toString();
    return { value: text, unit: units[i] };
}
