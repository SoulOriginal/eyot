// SPDX-License-Identifier: GPL-3.0-or-later
//
// Validation and migration of settings.json and preset files.
// Pure module. Documents are plain JS values (already parsed), or JSON text for the
// size check and parsing.
//
// Hard errors (the host keeps the last good file, Diagnostics shows the reason): not JSON, over
// 64 KiB, not an object, missing or non-integer schemaVersion, a newer schemaVersion, a failed
// migration, an invalid preset id. Soft problems (unknown keys, invalid values) are warnings: the
// value falls back to the default (settings) or to the inherited token (presets).

import * as T from "./tokens.mjs";
import * as A from "./activity.mjs";

export const SCHEMA_VERSION = 1;
export const MAX_FILE_BYTES = 65536;

// Migration steps: MIGRATIONS[kind][n] turns a document of version n into version n + 1.
// Version 1 is the first released format, so there are no steps yet; tests inject their own.
export const MIGRATIONS = { settings: {}, preset: {} };

const PRESET_ID_RE = /^[a-z0-9-]{1,40}$/;

// UTF-8 byte length of a JS string.
export function utf8Length(text) {
    let n = 0;
    for (const ch of text) {
        const cp = ch.codePointAt(0);
        n += cp < 0x80 ? 1 : (cp < 0x800 ? 2 : (cp < 0x10000 ? 3 : 4));
    }
    return n;
}

// Parses JSON text with the size limit. Returns {ok, value} or {ok: false, error}.
export function parseJson(text) {
    if (typeof text !== "string") return { ok: false, error: qsTr("not text") };
    if (utf8Length(text) > MAX_FILE_BYTES) return { ok: false, error: qsTr("file larger than 64 KiB") };
    try {
        return { ok: true, value: JSON.parse(text) };
    } catch (e) {
        return { ok: false, error: qsTr("not valid JSON: %1").arg(e.message) };
    }
}

function isObject(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

function deepCopy(v) {
    return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

// Brings a document to SCHEMA_VERSION step by step. Returns {ok, value, from} or {ok: false, error}.
export function migrate(doc, kind, migrations, targetVersion) {
    const steps = (migrations || MIGRATIONS)[kind] || {};
    const target = targetVersion === undefined ? SCHEMA_VERSION : targetVersion;
    if (!isObject(doc)) return { ok: false, error: qsTr("expected a JSON object") };
    const v = doc.schemaVersion;
    if (typeof v !== "number" || !Number.isInteger(v) || v < 0)
        return { ok: false, error: qsTr("schemaVersion: required integer") };
    if (v > target) return { ok: false, error: qsTr("schemaVersion %1 is newer than supported (%2)").arg(v).arg(target) };
    let cur = deepCopy(doc);
    for (let n = v; n < target; n++) {
        const step = steps[n];
        if (typeof step !== "function") return { ok: false, error: qsTr("no migration from schemaVersion %1").arg(n) };
        try {
            cur = step(cur);
        } catch (e) {
            return { ok: false, error: qsTr("migration from schemaVersion %1 failed: %2").arg(n).arg(e.message) };
        }
        if (!isObject(cur)) return { ok: false, error: qsTr("migration from schemaVersion %1 failed").arg(n) };
        cur.schemaVersion = n + 1;
    }
    return { ok: true, value: cur, from: v };
}

// ---------------------------------------------------------------------------------------------
// Settings

function v_bool(v) { return typeof v === "boolean" ? { ok: true, value: v } : { ok: false }; }

function v_int(lo, hi) {
    return function (v) {
        if (typeof v !== "number" || !Number.isFinite(v)) return { ok: false };
        const n = Math.round(v);
        return (n >= lo && n <= hi) ? { ok: true, value: n } : { ok: false };
    };
}

function v_real(lo, hi) {
    return function (v) {
        return (typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi) ? { ok: true, value: v } : { ok: false };
    };
}

function v_enum(values) {
    return function (v) { return values.indexOf(v) >= 0 ? { ok: true, value: v } : { ok: false }; };
}

function v_list(values, max) {
    return function (v) {
        if (!Array.isArray(v) || v.length > max) return { ok: false };
        const out = [];
        for (let i = 0; i < v.length; i++) {
            if (typeof v[i] !== "string" || (values && values.indexOf(v[i]) < 0)) return { ok: false };
            if (out.indexOf(v[i]) < 0) out.push(v[i]);
        }
        return { ok: true, value: out };
    };
}

// List of DNS host names (lower-cased, deduplicated), e.g. trusted cover-art hosts.
const HOST_RE = /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/;
function v_hosts(max) {
    return function (v) {
        if (!Array.isArray(v) || v.length > max) return { ok: false };
        const out = [];
        for (let i = 0; i < v.length; i++) {
            if (typeof v[i] !== "string") return { ok: false };
            const h = v[i].toLowerCase();
            if (!HOST_RE.test(h)) return { ok: false };
            if (out.indexOf(h) < 0) out.push(h);
        }
        return { ok: true, value: out };
    };
}

function v_numbers(lo, hi, max) {
    return function (v) {
        if (!Array.isArray(v) || v.length === 0 || v.length > max) return { ok: false };
        for (let i = 0; i < v.length; i++)
            if (typeof v[i] !== "number" || !Number.isFinite(v[i]) || v[i] < lo || v[i] > hi) return { ok: false };
        return { ok: true, value: v.slice() };
    };
}

// placement.panelThickness: "auto" or whole pixels.
function v_thickness(v) {
    if (v === "auto") return { ok: true, value: v };
    return v_int(16, 160)(v);
}

function v_presetId(v) {
    return (typeof v === "string" && PRESET_ID_RE.test(v)) ? { ok: true, value: v } : { ok: false };
}

function v_kindOrder(v) {
    if (!Array.isArray(v) || v.length === 0) return { ok: false };
    const seen = [];
    const out = [];
    for (let i = 0; i < v.length; i++) {
        const e = v[i];
        const kinds = Array.isArray(e) ? e : [e];
        if (kinds.length === 0) return { ok: false };
        for (let j = 0; j < kinds.length; j++) {
            if (A.KINDS.indexOf(kinds[j]) < 0 || seen.indexOf(kinds[j]) >= 0) return { ok: false };
            seen.push(kinds[j]);
        }
        out.push(Array.isArray(e) ? e.slice() : e);
    }
    return { ok: true, value: out };
}

const SHOW_OVER = ["critical", "timerFinished", "hud"].concat(A.KINDS.filter(function (k) { return k !== "hud"; }));
const PRIORITY = v_enum(A.PRIORITIES);

// [path, validator, default]. Durations of timeouts are seconds, mouse delays milliseconds.
const SETTINGS = [
    ["preset", v_presetId, T.DEFAULT_PRESET],
    ["appearance.animationStyle", v_enum(["off", "simple", "smooth", "expressive"]), "expressive"],
    // "pill" keeps everything inside the pill (no card, no circle, no pop-up beside it)
    ["presentation.mode", v_enum(["full", "pill"]), "full"],
    ["placement.mode", v_enum(["screen-top", "in-top-panel"]), "screen-top"],
    ["placement.panelThickness", v_thickness, "auto"],
    ["placement.panelInset", v_int(0, 16), 2],
    // Sit on the panel widget's anchor while there is one in a top panel
    ["placement.followAnchor", v_bool, true],
    ["screens.mode", v_enum(["primary", "all", "active"]), "primary"],
    ["mouse.hoverExpands", v_bool, true],
    ["mouse.hoverDelay", v_int(0, 5000), 400],
    ["mouse.leaveGrace", v_int(0, 5000), 160],
    ["mouse.clickOpensCard", v_bool, true],
    ["mouse.wheel", v_enum(["kind", "cycle", "none"]), "kind"],
    ["queue.maxCircles", v_int(1, 2), 1],
    ["queue.keepMediaVisible", v_bool, true],
    ["timeouts.hud", v_real(0.5, 10), 1.5],
    ["timeouts.flash", v_real(0.5, 10), 2.5],
    ["timeouts.alert", v_real(1, 30), 4],
    ["timeouts.transientWait", v_real(1, 60), 10],
    ["motion.enabled", v_bool, true],
    ["motion.reduce", v_bool, false],
    ["motion.overshoot", v_bool, true],
    ["motion.followPlasmaSpeed", v_bool, true],
    ["fullscreen.showOver", v_list(SHOW_OVER, 16), ["critical", "call", "timerFinished"]],
    ["privacy.dots", v_bool, true],
    ["privacy.hidePrivateWhileSharing", v_bool, true],
    ["priorities.kindOrder", v_kindOrder, A.DEFAULT_KIND_ORDER],
    ["api.enabled", v_bool, true],
    ["startup.autostart", v_bool, true],
    ["startup.dbusActivation", v_bool, true],
    // Built-in sources. Unknown ones are kept with a warning.
    ["sources.media.enabled", v_bool, true],
    ["sources.media.hideWhenPausedAfter", v_real(0, 3600), 120],
    ["sources.media.wheelStep", v_int(1, 25), 5],
    ["sources.media.fetchRemoteArt", v_bool, false],
    ["sources.media.equaliserTimeout", v_real(0, 3600), 30],
    ["sources.media.spectrum", v_bool, false],
    ["sources.media.trustedArtHosts", v_hosts(16), ["i.scdn.co"]],
    ["sources.clock.enabled", v_bool, true],
    ["sources.osd.enabled", v_bool, true],
    ["sources.osd.mode", v_enum(["mirror", "replace"]), "mirror"],
    ["sources.osd.huds", v_list(["volume", "mute", "microphone", "brightness", "keyboardBrightness",
                                 "layout", "powerProfile"], 16),
     ["volume", "mute", "microphone", "brightness", "keyboardBrightness", "layout", "powerProfile"]],
    ["sources.osd.keysOnly", v_bool, true],
    ["sources.dnd.enabled", v_bool, true],
    ["sources.dnd.flash", v_bool, true],
    ["sources.battery.enabled", v_bool, true],
    ["sources.battery.thresholds", v_numbers(1, 99, 3), [20, 10, 5]],
    ["sources.battery.chargeEvents", v_bool, true],
    ["sources.jobs.enabled", v_bool, true],
    ["sources.jobs.expiry", v_real(1, 600), 10],
    ["sources.privacy.enabled", v_bool, true],
    ["sources.privacy.microphone", v_bool, true],
    ["sources.privacy.camera", v_bool, true],
    ["sources.privacy.screen", v_bool, true],
    ["sources.notifications.enabled", v_bool, false],
    ["sources.notifications.duration", v_real(1, 60), 5],
    ["sources.notifications.showBody", v_bool, true],
    ["sources.notifications.denyList", v_list(null, 64), []],
    ["sources.timer.enabled", v_bool, true],
    ["sources.timer.quick", v_numbers(1, 600, 6), [5, 15, 25]],
    ["sources.timer.sound", v_bool, false],
    ["sources.network.enabled", v_bool, true],
    ["sources.network.wifi", v_bool, true],
    ["sources.network.wired", v_bool, true],
    ["sources.network.vpn", v_bool, true],
    ["sources.network.airplane", v_bool, true],
    ["sources.network.noInternet", v_enum(["activity", "flash", "off"]), "activity"],
    ["sources.network.showNames", v_bool, true],
    ["sources.bluetooth.enabled", v_bool, true],
    ["sources.bluetooth.connections", v_bool, true],
    ["sources.bluetooth.lowBattery", v_int(0, 50), 20],
    ["sources.audioOutput.enabled", v_bool, true],
    ["sources.audioOutput.ports", v_bool, true],
    ["sources.display.enabled", v_bool, true],
    ["sources.display.builtIn", v_bool, false],
    ["sources.drives.enabled", v_bool, true],
    // extras
    ["sources.kdeconnect.enabled", v_bool, true],
    ["sources.kdeconnect.calls", v_bool, true],
    ["sources.kdeconnect.muteButton", v_bool, true],
    ["sources.kdeconnect.missedCallFor", v_real(0, 3600), 600],
    ["sources.kdeconnect.battery", v_bool, true],
    ["sources.kdeconnect.lowBattery", v_int(5, 50), 15],
    ["sources.kdeconnect.files", v_bool, true],
    ["sources.kdeconnect.findPhone", v_bool, true],
    ["sources.nightlight.enabled", v_bool, true],
    ["sources.nightlight.transitions", v_bool, true],
    ["sources.health.enabled", v_bool, false],
    ["sources.health.disk", v_bool, true],
    ["sources.health.diskPercent", v_real(1, 50), 5],
    ["sources.health.diskGiB", v_real(0.5, 1000), 5],
    ["sources.health.temperature", v_bool, true],
    ["sources.health.tempLimit", v_int(40, 120), 95],
    ["sources.vault.enabled", v_bool, true],
    ["sources.vault.flash", v_bool, true]
];

const SETTINGS_INDEX = {};
for (let i = 0; i < SETTINGS.length; i++) SETTINGS_INDEX[SETTINGS[i][0]] = SETTINGS[i];

function setPath(obj, path, value) {
    const parts = path.split(".");
    let o = obj;
    for (let i = 0; i < parts.length - 1; i++) {
        if (!isObject(o[parts[i]])) o[parts[i]] = {};
        o = o[parts[i]];
    }
    o[parts[parts.length - 1]] = value;
}

function getPath(obj, path) {
    const parts = path.split(".");
    let o = obj;
    for (let i = 0; i < parts.length; i++) {
        if (!isObject(o) || !(parts[i] in o)) return undefined;
        o = o[parts[i]];
    }
    return o;
}

export function defaultSettings() {
    const out = { schemaVersion: SCHEMA_VERSION, tokenOverrides: {} };
    for (let i = 0; i < SETTINGS.length; i++) setPath(out, SETTINGS[i][0], deepCopy(SETTINGS[i][2]));
    setPath(out, "priorities.sources", {});
    return out;
}

// Validates settings (parsed object or JSON text). Returns
//   {ok: true, value: fullSettings, warnings, migratedFrom} or {ok: false, error}.
export function validateSettings(input, migrations) {
    let doc = input;
    if (typeof input === "string") {
        const p = parseJson(input);
        if (!p.ok) return p;
        doc = p.value;
    }
    const m = migrate(doc, "settings", migrations);
    if (!m.ok) return m;
    doc = m.value;
    const warnings = [];
    const out = defaultSettings();
    // Known leaves.
    for (let i = 0; i < SETTINGS.length; i++) {
        const path = SETTINGS[i][0];
        const v = getPath(doc, path);
        if (v === undefined) continue;
        const r = SETTINGS[i][1](v);
        if (r.ok) setPath(out, path, r.value);
        else warnings.push(qsTr("invalid value for %1, using the default").arg(path));
    }
    // tokenOverrides: tokens are validated when the preset is resolved; here only the shape.
    if (doc.tokenOverrides !== undefined) {
        if (isObject(doc.tokenOverrides)) {
            const tw = [];
            T.applyTokens(T.builtinFlat("classic"), doc.tokenOverrides, tw, "tokenOverrides");
            for (let i = 0; i < tw.length; i++) warnings.push(tw[i]);
            out.tokenOverrides = deepCopy(doc.tokenOverrides);
        } else {
            warnings.push(qsTr("invalid value for %1, using the default").arg("tokenOverrides"));
        }
    }
    // priorities.<source>: priority names per built-in source.
    if (isObject(doc.priorities)) {
        const keys = Object.keys(doc.priorities);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            if (k === "kindOrder") continue;
            if (!/^[A-Za-z][A-Za-z0-9]{0,31}$/.test(k)) {
                warnings.push(qsTr("unknown setting %1").arg("priorities." + k));
                continue;
            }
            const r = PRIORITY(doc.priorities[k]);
            if (r.ok) out.priorities.sources[k] = r.value;
            else warnings.push(qsTr("invalid value for %1, using the default").arg("priorities." + k));
        }
    }
    // Unknown keys: reported; unknown source options are kept for newer source versions.
    const walk = function (obj, prefix) {
        const keys = Object.keys(obj);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const path = prefix ? prefix + "." + k : k;
            if (!prefix && (k === "schemaVersion" || k === "tokenOverrides" || k === "priorities")) continue;
            if (SETTINGS_INDEX[path]) continue;
            const v = obj[k];
            const isGroup = SETTINGS.some(function (e) { return e[0].indexOf(path + ".") === 0; });
            if (isGroup && isObject(v)) {
                walk(v, path);
            } else if (isGroup) {
                warnings.push(qsTr("invalid value for %1, using the default").arg(path));
            } else {
                warnings.push(qsTr("unknown setting %1").arg(path));
                if (path.indexOf("sources.") === 0 && path.split(".").length >= 3) setPath(out, path, deepCopy(v));
            }
        }
    };
    walk(doc, "");
    return { ok: true, value: out, warnings: warnings, migratedFrom: m.from };
}

// ---------------------------------------------------------------------------------------------
// Presets

// Structural validation of one preset document (tokens are checked against the token table;
// invalid tokens are dropped with a warning so that the inherited value applies).
// Returns {ok: true, value, warnings, migratedFrom} or {ok: false, error}.
export function validatePreset(input, migrations) {
    let doc = input;
    if (typeof input === "string") {
        const p = parseJson(input);
        if (!p.ok) return p;
        doc = p.value;
    }
    const m = migrate(doc, "preset", migrations);
    if (!m.ok) return m;
    doc = m.value;
    const warnings = [];
    if (typeof doc.id !== "string" || !PRESET_ID_RE.test(doc.id))
        return { ok: false, error: qsTr("id: expected 1 to 40 characters of [a-z0-9-]") };
    const out = { schemaVersion: SCHEMA_VERSION, id: doc.id, name: doc.id, description: "", "extends": "classic", tokens: {} };
    if (doc.name !== undefined) {
        if (typeof doc.name === "string") out.name = A.sanitizeText(doc.name, 64, false);
        else warnings.push(qsTr("invalid value for %1").arg("name"));
    }
    if (doc.description !== undefined) {
        if (typeof doc.description === "string") out.description = A.sanitizeText(doc.description, 240, false);
        else warnings.push(qsTr("invalid value for %1").arg("description"));
    }
    if (doc["extends"] !== undefined) {
        const e = doc["extends"];
        if (e === null) out["extends"] = null;
        else if (typeof e === "string" && PRESET_ID_RE.test(e) && e !== doc.id) out["extends"] = e;
        else return { ok: false, error: qsTr("extends: expected a preset id or null") };
    }
    if (doc.tokens !== undefined && !isObject(doc.tokens)) return { ok: false, error: qsTr("tokens: expected an object") };
    if (isObject(doc.tokens)) {
        // Keep only valid known tokens; report the rest.
        const unknown = [];
        const flat = T.flatten(doc.tokens, unknown);
        for (let i = 0; i < unknown.length; i++) warnings.push(qsTr("unknown token %1").arg(unknown[i]));
        const springs = flat["motion.springs"] !== undefined ? T.validateToken("motion.springs", flat["motion.springs"]) : null;
        const springNames = springs && springs.ok ? Object.keys(springs.value) : null;
        const kept = {};
        const keys = Object.keys(flat);
        for (let i = 0; i < keys.length; i++) {
            const r = keys[i] === "motion.springs" ? springs : T.validateToken(keys[i], flat[keys[i]], springNames);
            if (r && r.ok) kept[keys[i]] = r.value;
            else warnings.push(qsTr("invalid value for %1, using the inherited one").arg(keys[i]));
        }
        out.tokens = T.unflatten(kept);
    }
    const other = Object.keys(doc);
    for (let i = 0; i < other.length; i++)
        if (["schemaVersion", "id", "name", "description", "extends", "tokens"].indexOf(other[i]) < 0)
            warnings.push(qsTr("unknown field %1").arg(other[i]));
    return { ok: true, value: out, warnings: warnings, migratedFrom: m.from };
}

// Import: validates, migrates and renames a preset whose id is built-in or
// already taken ("<id>-2", "<id>-3", ...). existingIds: ids of the user presets.
export function importPreset(input, existingIds, migrations) {
    const r = validatePreset(input, migrations);
    if (!r.ok) return r;
    const taken = (existingIds || []).concat(T.BUILTIN_IDS);
    let id = r.value.id;
    if (taken.indexOf(id) >= 0) {
        const base = id.length > 37 ? id.substr(0, 37) : id;
        let n = 2;
        while (taken.indexOf(base + "-" + n) >= 0) n++;
        id = base + "-" + n;
        r.warnings.push(qsTr("renamed to %1").arg(id));
    }
    r.value.id = id;
    return r;
}

// Validates a set of user presets (id → document) and drops invalid ones with a reason.
// Chains (extends) are checked by resolving every preset. Returns {presets, errors, warnings}.
export function validatePresetSet(documents) {
    const presets = {};
    const errors = {};
    const warnings = {};
    const ids = Object.keys(documents || {});
    for (let i = 0; i < ids.length; i++) {
        const r = validatePreset(documents[ids[i]]);
        if (!r.ok) {
            errors[ids[i]] = r.error;
            continue;
        }
        if (T.isBuiltin(r.value.id)) {
            errors[ids[i]] = qsTr("the id %1 is reserved for a built-in preset").arg(r.value.id);
            continue;
        }
        presets[r.value.id] = r.value;
        if (r.warnings.length) warnings[r.value.id] = r.warnings;
    }
    // A preset whose parent was dropped is dropped too, so repeat until nothing changes.
    let changed = true;
    while (changed) {
        changed = false;
        const valid = Object.keys(presets);
        for (let i = 0; i < valid.length; i++) {
            const c = T.resolveChain(valid[i], presets);
            if (!c.ok) {
                errors[valid[i]] = c.error;
                delete presets[valid[i]];
                changed = true;
            }
        }
    }
    return { presets: presets, errors: errors, warnings: warnings };
}
