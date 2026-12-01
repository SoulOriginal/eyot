// SPDX-License-Identifier: GPL-3.0-or-later
//
// Night Light: KWin's org.kde.KWin.NightLight properties, followed through
// PropertiesChanged, turned into at most one event per burst of changes. Pure functions.
//
// KWin announces each property on its own; turning Night Light on at night sends `enabled`,
// `running` and `daylight` one after the other. NightLightCore.qml lets a burst settle and then
// compares what it announced last with what is true now.

export const SETTLE_MS = 250;
export const MODE_CONSTANT = 0;     // KWin 6: 0 Constant, 1 DarkLight (by the time of day)

// The properties the source uses, from KWin's (GetAll or PropertiesChanged) names.
export function snapshot(props) {
    const p = props || {};
    const n = v => (isFinite(Number(v)) ? Number(v) : 0);
    return {
        available: p.available !== false,
        enabled: p.enabled === true,
        running: p.running === true,
        inhibited: p.inhibited === true,
        daylight: p.daylight !== false,
        mode: n(p.mode),
        target: n(p.targetTemperature),
        previousStart: n(p.previousTransitionDateTime),       // s since the epoch
        previousDuration: n(p.previousTransitionDuration),    // ms
        nextStart: n(p.scheduledTransitionDateTime)           // s since the epoch
    };
}

// Whether the properties say enough to compare (KWin sends `running` with every GetAll).
export function complete(props) {
    return !!props && typeof props.running === "boolean";
}

// announced: the snapshot of the last event (null right after start-up or a KWin restart: the
// first state is taken silently). Returns null or one event:
//   {type: "on", night, constant, target, nextStart}   Night Light started running
//   {type: "off"} / {type: "paused"}                   it stopped (switched off / suspended)
//   {type: "evening" | "morning", until}               a transition began (until: s, 0 = unknown)
export function settle(announced, current, options) {
    if (!announced || !current || !current.available)
        return null;
    if (announced.running !== current.running) {
        if (current.running)
            return {
                type: "on",
                night: current.mode === MODE_CONSTANT || !current.daylight,
                constant: current.mode === MODE_CONSTANT,
                target: current.target,
                nextStart: current.nextStart
            };
        return { type: current.inhibited && current.enabled ? "paused" : "off" };
    }
    const transitions = !options || options.transitions !== false;
    if (transitions && current.running && current.mode !== MODE_CONSTANT && announced.daylight !== current.daylight) {
        const until = current.previousStart > 0 && current.previousDuration > 0
                      ? current.previousStart + Math.round(current.previousDuration / 1000) : 0;
        return { type: current.daylight ? "morning" : "evening", until: until };
    }
    return null;
}
