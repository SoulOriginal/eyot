// SPDX-License-Identifier: GPL-3.0-or-later
//
// System health (off by default): low free space on local disks and overheating,
// from the readings of HealthProbe (C++). Pure functions; HealthCore.qml shows the results.
//
// Disk: low when free space is below `diskPercent` % of the size AND below `diskGiB` GiB, so a
// large disk with plenty of room left is never reported. A low disk stays low until it has one
// point and one GiB more than that.
// Temperature: a sensor is hot when two readings in a row reach its limit, the user's
// `tempLimit` or 5 °C below the sensor's own critical temperature, whichever is lower. It cools
// down 5 °C below the limit.

export const GIB = 1024 * 1024 * 1024;
export const SUSTAINED_READINGS = 2;
export const CRITICAL_MARGIN = 5;
export const COOL_HYSTERESIS = 5;

function clamp(v, lo, hi, fallback) {
    const n = Number(v);
    return isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fallback;
}

export function limitsOf(options) {
    const o = options || {};
    return {
        diskPercent: clamp(o.diskPercent, 1, 50, 5),
        diskGiB: clamp(o.diskGiB, 0.5, 1000, 5),
        tempLimit: clamp(o.tempLimit, 40, 120, 95)
    };
}

export function initialState() {
    return { low: {}, sensors: {} };
}

// ---- disks ------------------------------------------------------------------------------

export function diskLow(d, limits, wasLow) {
    const size = Number(d.size);
    const avail = Number(d.avail);
    if (!(size > 0) || !(avail >= 0))
        return false;
    const percent = avail / size * 100;
    const gib = avail / GIB;
    return wasLow ? percent < limits.diskPercent + 1 && gib < limits.diskGiB + 1
                  : percent < limits.diskPercent && gib < limits.diskGiB;
}

// list: [{mount, size, avail}] → {state, low: [{mount, size, avail, percent}] sorted by mount,
// added: a disk became low}.
export function disks(state, list, options) {
    const limits = limitsOf(options);
    const before = (state && state.low) || {};
    const low = {};
    const out = [];
    let added = false;
    const n = list && typeof list.length === "number" ? Math.min(list.length, 256) : 0;
    for (let i = 0; i < n; i++) {
        const d = list[i];
        if (!d || typeof d.mount !== "string" || d.mount === "" || low[d.mount])
            continue;
        if (!diskLow(d, limits, before[d.mount] === true))
            continue;
        low[d.mount] = true;
        if (before[d.mount] !== true)
            added = true;
        out.push({ mount: d.mount, size: Number(d.size), avail: Number(d.avail),
                   percent: Number(d.avail) / Number(d.size) * 100 });
    }
    out.sort((a, b) => (a.mount < b.mount ? -1 : a.mount > b.mount ? 1 : 0));
    return { state: Object.assign({}, state || initialState(), { low: low }), low: out, added: added };
}

// ---- temperatures -----------------------------------------------------------------------

export function limitOf(sensor, tempLimit) {
    const c = Number(sensor && sensor.critical);
    return c > 0 ? Math.min(tempLimit, c - CRITICAL_MARGIN) : tempLimit;
}

// A short name for a sensor chip: "cpu", "gpu", "ssd", "memory", "wifi", "battery" or "" (then
// the chip and its label are shown as they are).
export function category(chip) {
    const c = String(chip || "").toLowerCase();
    if (/^(coretemp|k10temp|k8temp|zenpower|x86_pkg_temp|cpu_thermal|cpu-thermal|tcpu|via_cputemp)/.test(c))
        return "cpu";
    if (/^(amdgpu|radeon|nouveau|i915|xe|gpu)/.test(c))
        return "gpu";
    if (/^nvme/.test(c))
        return "ssd";
    if (/^(spd5118|jc42|ee1004)/.test(c))
        return "memory";
    if (/^(iwlwifi|ath1|mt79|rtw)/.test(c))
        return "wifi";
    if (/^(bat|battery)/.test(c))
        return "battery";
    return "";
}

// list: [{id, chip, label, celsius, critical}] → {state, hot: the sensor furthest over its limit
// ({id, chip, label, celsius, limit}) or null, started: nothing was hot before, ended: something
// was hot and nothing is now}.
export function temperatures(state, list, options) {
    const limits = limitsOf(options);
    const before = (state && state.sensors) || {};
    const sensors = {};
    let hot = null;
    let wasHot = false;
    for (const id of Object.keys(before))
        if (before[id].hot) wasHot = true;
    const n = list && typeof list.length === "number" ? Math.min(list.length, 512) : 0;
    for (let i = 0; i < n; i++) {
        const s = list[i];
        const c = Number(s && s.celsius);
        if (!s || typeof s.id !== "string" || !isFinite(c) || sensors[s.id])
            continue;
        const limit = limitOf(s, limits.tempLimit);
        const prev = before[s.id] || { count: 0, hot: false };
        const count = c >= limit ? prev.count + 1 : 0;
        const isHot = prev.hot ? c >= limit - COOL_HYSTERESIS : count >= SUSTAINED_READINGS;
        sensors[s.id] = { count: count, hot: isHot };
        if (isHot && (!hot || c - limit > hot.celsius - hot.limit))
            hot = { id: s.id, chip: String(s.chip || ""), label: String(s.label || ""), celsius: c, limit: limit };
    }
    return {
        state: Object.assign({}, state || initialState(), { sensors: sensors }),
        hot: hot,
        started: hot !== null && !wasHot,
        ended: hot === null && wasHot
    };
}
