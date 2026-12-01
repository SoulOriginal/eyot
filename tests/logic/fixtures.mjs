// SPDX-License-Identifier: GPL-3.0-or-later
//
// Shared fixtures for the logic tests. Invented data only; time is always injected.

import * as Q from "../../qml/logic/queue.mjs";
import * as E from "../../qml/logic/engine.mjs";
import * as S from "../../qml/logic/schema.mjs";
import * as T from "../../qml/logic/tokens.mjs";

export const T0 = 1764000000000;          // an arbitrary fixed "now"
export const ALICE = ":1.10";
export const BOB = ":1.20";
export const CAROL = ":1.30";
export const TOKEN = "tok-0123456789abcdef";      // 20 printable characters
export const MEDIA = "builtin:media";
export const OSD = "builtin:osd";

export function settings(patch) {
    const s = S.defaultSettings();
    if (patch) merge(s, patch);
    return s;
}

function merge(target, patch) {
    const keys = Object.keys(patch);
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const v = patch[k];
        if (v !== null && typeof v === "object" && !Array.isArray(v) && target[k] && typeof target[k] === "object" &&
            !Array.isArray(target[k]))
            merge(target[k], v);
        else
            target[k] = v;
    }
    return target;
}

// Queue context.
export function ctx(now, extra) {
    const c = { now: now, settings: settings(), env: {}, ui: { cardOpen: false, pointerInside: false } };
    if (extra) merge(c, extra);
    return c;
}

// Applies a queue operation and fails loudly on an unexpected error.
export function ok(r) {
    if (r.error) throw new Error("unexpected " + r.error + ": " + r.message);
    return r;
}

// Deterministic text measure: 7 px per character for every role.
export function measure(text) {
    let n = 0;
    for (const ch of String(text)) n++;
    return n * 7;
}

// Engine world with the classic preset (literal colours, hidden idle) unless given.
export function world(options) {
    const o = options || {};
    return E.createWorld({
        settings: o.settings || settings(o.settingsPatch),
        tokens: o.tokens || T.defaultTokens(o.preset || "classic"),
        env: o.env || { screenWidth: 1920 }
    });
}

// Runs an engine call and returns the new world, collecting effects into `log` if given.
export function step(r, log) {
    if (r.error) throw new Error("unexpected " + r.error + ": " + r.message);
    if (log) for (let i = 0; i < r.effects.length; i++) log.push(r.effects[i]);
    return r.world;
}

export function closedOf(effects) {
    return effects.filter(function (e) { return e.type === "closed"; })
                  .map(function (e) { return e.id + ":" + e.reason; });
}

export function view(w, now) {
    return E.apiState(w, now).view;
}

export function createState() {
    return Q.createState();
}
