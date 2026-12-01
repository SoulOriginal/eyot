// SPDX-License-Identifier: GPL-3.0-or-later
//
// Host-side helpers of Main.qml (pure functions, no Qt imports): the
// settings and presets the host read from disk turned into what the model and
// the view take — validated settings (schema.mjs) and resolved preset tokens
// (tokens.mjs) with "auto" taken from Plasma's colour scheme.

import * as Schema from "../logic/schema.mjs";
import * as Tokens from "../logic/tokens.mjs";

// Values handed over from C++ may hold Qt sequence objects instead of arrays
// (a QVariantList inside a QVariantMap): copy into plain objects and arrays.
export function plain(v) {
    if (v === null || typeof v !== "object")
        return v;
    if (Array.isArray(v) || (typeof v.length === "number" && Object.keys(v).every(k => /^\d+$/.test(k))))
        return Array.prototype.map.call(v, plain);
    const out = {};
    for (const k of Object.keys(v))
        out[k] = plain(v[k]);
    return out;
}

// Host.plasmaTheme ({colors: {Header, Window, Selection}, accentColor, font: {family}})
// as the kdeglobals groups tokens.mjs reads ("Colors:Header", ..., "General").
export function scheme(theme) {
    const t = theme && typeof theme === "object" ? theme : {};
    const colors = t.colors && typeof t.colors === "object" ? t.colors : {};
    const out = {};
    for (const group of ["Header", "Window", "Selection"]) {
        if (colors[group] && typeof colors[group] === "object")
            out["Colors:" + group] = plain(colors[group]);
    }
    const general = {};
    if (typeof t.accentColor === "string" && t.accentColor !== "")
        general.AccentColor = t.accentColor;
    if (t.font && typeof t.font.family === "string" && t.font.family !== "")
        general.font = t.font.family;
    out.General = general;
    return out;
}

// The user's presets among Host.presets (built-in ones come from tokens.mjs).
export function userPresets(all) {
    const out = {};
    const p = plain(all) || {};
    for (const id of Object.keys(p)) {
        if (p[id] && typeof p[id] === "object" && p[id].builtin !== true) {
            const doc = Object.assign({}, p[id]);
            delete doc.builtin;
            out[id] = doc;
        }
    }
    return out;
}

// Validated settings, or `previous` when the file does not validate
// (a broken file keeps the last good settings); no file (an empty object) means
// the defaults. Returns {value, warnings}.
export function settings(raw, previous) {
    const doc = plain(raw);
    if (!doc || typeof doc !== "object" || Object.keys(doc).length === 0)
        return { value: Schema.defaultSettings(), warnings: [] };
    const r = Schema.validateSettings(doc);
    if (r.ok)
        return { value: r.value, warnings: r.warnings || [] };
    return { value: previous || Schema.defaultSettings(), warnings: ["settings: " + r.error] };
}

// Resolved tokens of the chosen preset; an unknown or broken preset falls back
// to the default one. Returns {tokens, presetId, warnings}.
export function tokens(validSettings, presets, theme) {
    const s = validSettings || Schema.defaultSettings();
    const set = Schema.validatePresetSet(userPresets(presets));
    const warnings = [];
    for (const id of Object.keys(set.errors))
        warnings.push("preset " + id + ": " + set.errors[id]);
    const sc = scheme(theme);
    let r = Tokens.resolveTokens(s.preset, set.presets, s.tokenOverrides, sc);
    if (!r.ok) {
        warnings.push("preset " + s.preset + ": " + r.error + "; using " + Tokens.DEFAULT_PRESET);
        r = Tokens.resolveTokens(Tokens.DEFAULT_PRESET, set.presets, s.tokenOverrides, sc);
    }
    return { tokens: r.tokens, presetId: r.presetId, warnings: warnings.concat(r.warnings || []) };
}
