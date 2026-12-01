// SPDX-License-Identifier: GPL-3.0-or-later
//
// Battery and charging: the rules as pure functions over UPower's DisplayDevice
// properties. No Qt imports, no clock.
//
//   let s = Battery.initialState();
//   const r = Battery.update(s, properties, options);   // properties: merged a{sv} of the device
//   s = r.state;                                         // r.events: what to show, r.status: chrome
//
// Events never come once per percent: plug and unplug, fully charged (once per charge cycle),
// and the thresholds (default 20, 10, 5 %): the first is a flash, the second starts a sticky
// high-priority activity that the third escalates to critical with an alert. A threshold is
// armed again when the level rises 2 points above it or charging starts.

// org.freedesktop.UPower.Device State
export const STATE = {
    unknown: 0,
    charging: 1,
    discharging: 2,
    empty: 3,
    fullyCharged: 4,
    pendingCharge: 5,
    pendingDischarge: 6
};

// org.freedesktop.UPower.Device Type
export const TYPE_BATTERY = 2;

export const REARM_POINTS = 2;
// The status cluster shows the ring below this level even on mains power.
export const STATUS_LEVEL = 30;

export function initialState() {
    return {
        known: false,       // a first complete reading arrived
        present: false,
        level: 0,           // percent 0..100
        upState: 0,
        plugged: false,
        armed: [],          // per threshold (sorted high to low)
        fullShown: false,   // "fully charged" already reported in this charge cycle
        low: 0              // 0 none, 1 ongoing low activity, 2 escalated to critical
    };
}

export function thresholdsOf(options) {
    const v = options ? options.thresholds : null;
    const t = v && typeof v !== "string" && typeof v.length === "number" ? Array.prototype.slice.call(v) : [20, 10, 5];
    const out = [];
    for (let i = 0; i < t.length && out.length < 3; i++) {
        const n = Number(t[i]);
        if (isFinite(n) && n >= 1 && n <= 99 && out.indexOf(n) < 0)
            out.push(n);
    }
    out.sort(function (a, b) { return b - a; });
    return out;
}

function pluggedState(upState) {
    return upState === STATE.charging || upState === STATE.fullyCharged || upState === STATE.pendingCharge;
}

function knownState(upState) {
    return upState >= 1 && upState <= 6;
}

function num(v, fallback) {
    const n = Number(v);
    return isFinite(n) ? n : fallback;
}

// Seconds of the time estimate that fits the state: until full while charging, left while
// discharging; 0 when UPower does not know.
export function estimate(props, plugged) {
    const p = props || {};
    const s = plugged ? num(p.TimeToFull, 0) : num(p.TimeToEmpty, 0);
    return s > 0 ? Math.round(s) : 0;
}

// The status cluster item: a ring on battery, below 30 % or while charging.
export function statusOf(state) {
    if (!state.known || !state.present)
        return null;
    const charging = state.upState === STATE.charging;
    return {
        show: !state.plugged || state.level < STATUS_LEVEL || charging,
        level: Math.max(0, Math.min(1, state.level / 100)),
        charging: charging,
        plugged: state.plugged
    };
}

// props: the device's properties as known so far (IsPresent, Type, Percentage, State,
// TimeToEmpty, TimeToFull); options: {thresholds, chargeEvents}.
// True while a present battery is known to discharge (environment `onBattery`: other sources,
// e.g. media, lower their frame rate on battery).
export function onBattery(state) {
    return !!state && state.known === true && state.present === true && state.plugged === false;
}

// Returns {state, events, status}. Event types:
//   {type: "plug", plugged, charging, level, seconds}      plugged in or unplugged
//   {type: "full", level}                                   fully charged
//   {type: "low", level, threshold}                         flash at the first threshold
//   {type: "lowActivity", level, critical, alert, threshold} start or update the ongoing activity
//   {type: "lowEnd"}                                        end the ongoing activity
export function update(prev, props, options) {
    const p = props || {};
    const o = options || {};
    const chargeEvents = o.chargeEvents !== false;
    const t = thresholdsOf(o);
    const s = Object.assign({}, prev, { armed: prev.armed.slice() });
    while (s.armed.length < t.length) s.armed.push(true);
    s.armed.length = t.length;
    const events = [];

    const type = num(p.Type, TYPE_BATTERY);
    const present = p.IsPresent === true && (type === TYPE_BATTERY || type === 0);
    const upState = num(p.State, 0);
    const level = Math.max(0, Math.min(100, num(p.Percentage, 0)));

    if (!present) {
        if (s.low > 0) events.push({ type: "lowEnd" });
        const gone = initialState();
        gone.known = true;
        return { state: gone, events: events, status: null };
    }
    if (!knownState(upState)) {
        // UPower reports "unknown" for a moment around plugging; keep the last state.
        s.level = level;
        s.present = true;
        return { state: s, events: events, status: statusOf(s) };
    }

    const plugged = pluggedState(upState);
    const first = !s.known || !s.present;

    if (first) {
        s.known = true;
        s.present = true;
        s.level = level;
        s.upState = upState;
        s.plugged = plugged;
        s.fullShown = upState === STATE.fullyCharged;
        // Thresholds already below are not "crossed" now; the ongoing warning still shows.
        for (let i = 0; i < t.length; i++)
            s.armed[i] = plugged || level >= t[i];
        if (!plugged && t.length > 1 && level < t[1]) {
            s.low = t.length > 2 && level < t[2] ? 2 : 1;
            events.push({ type: "lowActivity", level: level, critical: s.low === 2, alert: false,
                          threshold: s.low === 2 ? t[2] : t[1] });
        }
        return { state: s, events: events, status: statusOf(s) };
    }

    // Plug and unplug.
    if (plugged !== s.plugged) {
        if (chargeEvents)
            events.push({ type: "plug", plugged: plugged, charging: upState === STATE.charging,
                          level: level, seconds: estimate(p, plugged) });
        if (plugged) {
            for (let i = 0; i < t.length; i++) s.armed[i] = true;
            if (s.low > 0) {
                events.push({ type: "lowEnd" });
                s.low = 0;
            }
        } else {
            s.fullShown = false;          // a new charge cycle starts at the next plug
        }
    }

    // Fully charged, once per cycle.
    if (upState === STATE.fullyCharged && !s.fullShown) {
        s.fullShown = true;
        if (chargeEvents && plugged)
            events.push({ type: "full", level: level });
    }

    // Re-arm thresholds the level climbed back above.
    for (let i = 0; i < t.length; i++) {
        if (!s.armed[i] && level >= t[i] + REARM_POINTS)
            s.armed[i] = true;
    }

    // Falling below thresholds while on battery.
    if (!plugged) {
        let crossed = -1;
        for (let i = 0; i < t.length; i++) {
            if (s.armed[i] && level < t[i]) {
                s.armed[i] = false;
                crossed = i;
            }
        }
        if (crossed === 0 && !(t.length > 1 && level < t[1])) {
            events.push({ type: "low", level: level, threshold: t[0] });
        } else if (crossed >= 1) {
            const critical = crossed >= 2;
            const escalate = critical && s.low < 2;
            if (s.low === 0 || escalate) {
                s.low = critical ? 2 : Math.max(1, s.low);
                events.push({ type: "lowActivity", level: level, critical: s.low === 2, alert: escalate,
                              threshold: t[crossed] });
            }
        } else if (s.low > 0 && Math.round(level) !== Math.round(s.level)) {
            // Keep the ongoing activity's level current (updated in place, no new pop-up).
            events.push({ type: "lowActivity", level: level, critical: s.low === 2, alert: false,
                          threshold: s.low === 2 ? t[2] : t[1] });
        }
    }

    s.level = level;
    s.upState = upState;
    s.plugged = plugged;
    return { state: s, events: events, status: statusOf(s) };
}

// "1 h 05 min", "42 min" from seconds (rounded to minutes); "" when unknown. `units` gives the
// translated patterns: {hm: "%1 h %2 min", m: "%1 min"}.
export function formatDuration(seconds, units) {
    const u = units || { hm: "%1 h %2 min", m: "%1 min" };
    const total = Math.round(num(seconds, 0) / 60);
    if (total <= 0) return "";
    const h = Math.floor(total / 60);
    const m = total % 60;
    if (h > 0)
        return u.hm.replace("%1", String(h)).replace("%2", m < 10 ? "0" + m : String(m));
    return u.m.replace("%1", String(m));
}
