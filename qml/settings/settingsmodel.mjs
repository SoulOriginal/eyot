// SPDX-License-Identifier: GPL-3.0-or-later
//
// The settings window's model: a working copy of
// settings.json and of the user's presets, edits on it, and the plan of file writes that "Apply"
// carries out. Validation and migration are schema.mjs's, token rules tokens.mjs's, so the window
// accepts exactly what the host accepts.
//
// Rules:
//   - settings.json keeps only values that differ from the defaults, plus every key the window
//     does not know (newer versions, hand edits): nothing the user wrote is lost.
//   - Built-in presets are read-only. Editing a token of a built-in preset makes a user copy
//     ("<id>-custom", extends the built-in) and selects it; a copy left without changes is not
//     saved. A user preset stores only the tokens that differ from its parent.
//   - A token present in settings.tokenOverrides is edited there (that value is the one shown).
//   - Preset files are managed at once (import, duplicate, rename, delete); settings and token
//     edits wait for Apply.
//
// State objects are plain data and never changed in place: every edit returns a new state.
// Pure module: no Qt imports.

import * as Schema from "../logic/schema.mjs";
import * as Tokens from "../logic/tokens.mjs";
import * as Activity from "../logic/activity.mjs";

export const PRESET_ID_RE = /^[a-z0-9-]{1,40}$/;
export const MAX_NAME = 64;
export const MAX_DESCRIPTION = 240;

// Names and descriptions of the built-in presets (presets/*.json, in English) for the translation
// tools (docs/translations.md). createState shows them in the user's language while the file's
// text matches one of these; a changed or unknown text stays as the file has it.
export const BUILTIN_TEXTS = [
    QT_TRANSLATE_NOOP("presets", "Classic black"),
    QT_TRANSLATE_NOOP("presets", "Opaque black pill with white text, close to the well-known phone island. Hidden when idle."),
    QT_TRANSLATE_NOOP("presets", "Three parts"),
    QT_TRANSLATE_NOOP("presets", "Capsule with the date on the left, the time at the exact centre and a status cluster on the right. Colours, accent and font follow the Plasma colour scheme."),
    QT_TRANSLATE_NOOP("presets", "Glass"),
    QT_TRANSLATE_NOOP("presets", "Translucent glass with background blur, a gradient edge, a soft shadow and a teal accent."),
    QT_TRANSLATE_NOOP("presets", "Clean"),
    QT_TRANSLATE_NOOP("presets", "A plain black capsule: the date dimmed on the left, the time at the exact centre, nothing else until something happens. Fits in a top panel in place of its clock.")
];

function builtinText(text) {
    return typeof text === "string" && text !== "" ? qsTranslate("presets", text) : text;
}

// ---------------------------------------------------------------------------------------------
// Helpers

export function isObject(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

export function clone(v) {
    return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

export function equal(a, b) {
    return JSON.stringify(a === undefined ? null : a) === JSON.stringify(b === undefined ? null : b);
}

export function getPath(obj, path) {
    const parts = path.split(".");
    let o = obj;
    for (let i = 0; i < parts.length; i++) {
        if (!isObject(o) || !Object.prototype.hasOwnProperty.call(o, parts[i]))
            return undefined;
        o = o[parts[i]];
    }
    return o;
}

// Sets in place (on a copy made by the caller).
function setPathIn(obj, path, value) {
    const parts = path.split(".");
    let o = obj;
    for (let i = 0; i < parts.length - 1; i++) {
        if (!isObject(o[parts[i]]))
            o[parts[i]] = {};
        o = o[parts[i]];
    }
    o[parts[parts.length - 1]] = value;
}

// Deletes in place and removes groups left empty.
function deletePathIn(obj, path) {
    const parts = path.split(".");
    const stack = [obj];
    let o = obj;
    for (let i = 0; i < parts.length - 1; i++) {
        if (!isObject(o[parts[i]]))
            return;
        o = o[parts[i]];
        stack.push(o);
    }
    delete o[parts[parts.length - 1]];
    for (let i = parts.length - 2; i >= 0; i--) {
        const child = stack[i + 1];
        if (Object.keys(child).length === 0)
            delete stack[i][parts[i]];
        else
            break;
    }
}

function sanitizeName(text, max) {
    return Activity.sanitizeText(String(text === undefined || text === null ? "" : text), max, false);
}

// ---------------------------------------------------------------------------------------------
// Files

// JSON as written by the window: two-space indent, schemaVersion first, final newline.
export function serialize(doc) {
    const out = {};
    if (doc && doc.schemaVersion !== undefined)
        out.schemaVersion = doc.schemaVersion;
    const keys = Object.keys(doc || {});
    for (let i = 0; i < keys.length; i++)
        if (keys[i] !== "schemaVersion")
            out[keys[i]] = doc[keys[i]];
    return JSON.stringify(out, null, 2) + "\n";
}

// A preset document in the field order of the built-in files.
export function serializePreset(doc) {
    const out = { schemaVersion: doc.schemaVersion === undefined ? Schema.SCHEMA_VERSION : doc.schemaVersion,
                  id: doc.id, name: doc.name, description: doc.description || "",
                  "extends": doc["extends"] === undefined ? "classic" : doc["extends"],
                  tokens: doc.tokens || {} };
    return JSON.stringify(out, null, 2) + "\n";
}

// ---------------------------------------------------------------------------------------------
// Loading

// Settings text (null: no file). Returns {doc, error, warnings}. A file that does not validate
// (not JSON, too large, newer schemaVersion) gives an empty document and the reason: the window
// starts from the defaults and Apply replaces the file.
export function loadSettings(text) {
    if (text === null || text === undefined)
        return { doc: { schemaVersion: Schema.SCHEMA_VERSION }, error: "", warnings: [] };
    const r = Schema.validateSettings(String(text));
    if (!r.ok)
        return { doc: { schemaVersion: Schema.SCHEMA_VERSION }, error: r.error, warnings: [] };
    // The migrated document in file form (validateSettings returns the expanded value).
    const p = Schema.parseJson(String(text));
    const m = Schema.migrate(p.value, "settings");
    const doc = m.ok ? m.value : { schemaVersion: Schema.SCHEMA_VERSION };
    return { doc: doc, error: "", warnings: r.warnings || [] };
}

// input: {settingsText: text|null, builtinTexts: [text], presetFiles: [{file, text, error}]}
export function createState(input) {
    const inp = input || {};
    const s = loadSettings(inp.settingsText === undefined ? null : inp.settingsText);
    const builtins = {};
    const order = [];
    const builtinTexts = inp.builtinTexts || [];
    for (let i = 0; i < builtinTexts.length; i++) {
        const r = Schema.validatePreset(String(builtinTexts[i]));
        if (r.ok && !builtins[r.value.id]) {
            builtins[r.value.id] = Object.assign(r.value, { name: builtinText(r.value.name),
                                                            description: builtinText(r.value.description) });
            order.push(r.value.id);
        }
    }
    // tokens.mjs knows its built-ins even without files.
    for (let i = Tokens.BUILTIN_IDS.length - 1; i >= 0; i--) {
        const id = Tokens.BUILTIN_IDS[i];
        if (!builtins[id]) {
            builtins[id] = { schemaVersion: Schema.SCHEMA_VERSION, id: id, name: id, description: "",
                             "extends": null, tokens: Tokens.unflatten(Tokens.builtinFlat(id)) };
        }
        const at = order.indexOf(id);
        if (at >= 0)
            order.splice(at, 1);
        order.unshift(id);
    }
    const user = {};
    const errors = [];
    const warnings = {};
    const files = inp.presetFiles || [];
    for (let i = 0; i < files.length; i++) {
        const f = files[i];
        if (f.error) {
            errors.push({ file: f.file, error: f.error });
            continue;
        }
        const r = Schema.validatePreset(String(f.text));
        if (!r.ok) {
            errors.push({ file: f.file, error: r.error });
            continue;
        }
        if (builtins[r.value.id]) {
            errors.push({ file: f.file, error: qsTr("the id %1 belongs to a built-in preset").arg(r.value.id) });
            continue;
        }
        if (user[r.value.id]) {
            errors.push({ file: f.file, error: qsTr("duplicate id %1").arg(r.value.id) });
            continue;
        }
        user[r.value.id] = { file: f.file, doc: r.value };
        if (r.warnings.length)
            warnings[r.value.id] = r.warnings;
    }
    // Presets whose chain does not resolve are listed as errors (the host drops them too).
    const state = {
        doc: s.doc, savedDoc: clone(s.doc), settingsError: s.error, settingsWarnings: s.warnings,
        builtins: builtins, builtinOrder: order,
        user: user, savedUser: clone(user), presetErrors: errors, presetWarnings: warnings,
        autoCopies: [], lastError: ""
    };
    const docs = chainDocs(state);
    const ids = Object.keys(user);
    for (let i = 0; i < ids.length; i++) {
        const c = Tokens.resolveChain(ids[i], docs);
        if (!c.ok)
            errors.push({ file: user[ids[i]].file, error: c.error });
    }
    return state;
}

// ---------------------------------------------------------------------------------------------
// Presets: catalogue and token values

export function isBuiltin(state, id) {
    return !!state.builtins[id];
}

// Documents that resolveChain needs besides tokens.mjs's own built-ins: the user presets and any
// shipped preset tokens.mjs does not know.
export function chainDocs(state) {
    const out = {};
    const b = Object.keys(state.builtins);
    for (let i = 0; i < b.length; i++)
        if (!Tokens.isBuiltin(b[i]))
            out[b[i]] = state.builtins[b[i]];
    const u = Object.keys(state.user);
    for (let i = 0; i < u.length; i++)
        out[u[i]] = state.user[u[i]].doc;
    return out;
}

// Presets as the host gets them (Host.presets: id → document with a builtin flag), for
// host/config.mjs, so that the preview resolves exactly like the island.
export function hostPresets(state) {
    const out = {};
    const b = Object.keys(state.builtins);
    for (let i = 0; i < b.length; i++)
        out[b[i]] = Object.assign({}, state.builtins[b[i]], { builtin: true });
    const u = Object.keys(state.user);
    for (let i = 0; i < u.length; i++)
        out[u[i]] = Object.assign({}, state.user[u[i]].doc, { builtin: false });
    return out;
}

export function presetDoc(state, id) {
    if (state.user[id])
        return state.user[id].doc;
    return state.builtins[id] || null;
}

export function presetName(state, id) {
    const d = presetDoc(state, id);
    return d && d.name ? d.name : id;
}

// [{id, name, description, builtin, extends, file, active, saved, used}] — built-ins first in
// their order, then user presets by name.
export function presetList(state) {
    const active = activePresetId(state);
    const out = [];
    for (let i = 0; i < state.builtinOrder.length; i++) {
        const d = state.builtins[state.builtinOrder[i]];
        out.push({ id: d.id, name: d.name, description: d.description || "", builtin: true,
                   "extends": null, file: "", active: d.id === active, saved: true });
    }
    const ids = Object.keys(state.user).sort(function (a, b) {
        const na = presetName(state, a).toLowerCase(), nb = presetName(state, b).toLowerCase();
        return na < nb ? -1 : (na > nb ? 1 : (a < b ? -1 : 1));
    });
    for (let i = 0; i < ids.length; i++) {
        const e = state.user[ids[i]];
        out.push({ id: ids[i], name: e.doc.name || ids[i], description: e.doc.description || "", builtin: false,
                   "extends": e.doc["extends"] === undefined ? "classic" : e.doc["extends"], file: e.file,
                   active: ids[i] === active, saved: !!state.savedUser[ids[i]] });
    }
    return out;
}

// Flat tokens of a preset (no overrides, "auto" kept): {ok, flat} or {ok: false, error}.
export function presetFlat(state, id) {
    return Tokens.resolveChain(id, chainDocs(state));
}

// The values a preset's own tokens are compared with: its parent's (for a built-in, itself).
export function parentFlat(state, id) {
    const e = state.user[id];
    if (!e)
        return presetFlat(state, id);
    const parent = e.doc["extends"] === undefined ? "classic" : e.doc["extends"];
    if (parent === null)
        return { ok: true, flat: Tokens.builtinFlat("classic") };
    return presetFlat(state, parent);
}

// ---------------------------------------------------------------------------------------------
// Settings values

// Settings as the host would use them: schema.mjs's validated value. Returns {value, warnings}.
export function effectiveSettings(state) {
    const r = Schema.validateSettings(state.doc);
    const value = r.ok ? r.value : Schema.defaultSettings();
    const warnings = r.ok ? (r.warnings || []) : [r.error];
    return { value: value, warnings: warnings };
}

export function activePresetId(state) {
    const v = effectiveSettings(state).value.preset;
    return presetDoc(state, v) ? v : Tokens.DEFAULT_PRESET;
}

// Default of a settings path ("" for a priority: the source's own).
export function settingDefault(path) {
    const m = /^priorities\.([a-z][A-Za-z0-9]{0,31})$/.exec(path);
    if (m && path !== "priorities.kindOrder")
        return "";
    if (/^sources\.[a-z][A-Za-z0-9]{0,31}\.timeout$/.test(path))
        return null;
    return getPath(Schema.defaultSettings(), path);
}

// Value of a settings path in an effective settings value (from effectiveSettings).
export function settingValue(effective, path) {
    const m = /^priorities\.([a-z][A-Za-z0-9]{0,31})$/.exec(path);
    if (m && path !== "priorities.kindOrder") {
        const p = effective.priorities && effective.priorities.sources ? effective.priorities.sources[m[1]] : undefined;
        return typeof p === "string" ? p : "";
    }
    if (/^sources\.[a-z][A-Za-z0-9]{0,31}\.timeout$/.test(path)) {
        const v = getPath(effective, path);
        return typeof v === "number" && Number.isFinite(v) ? v : null;
    }
    return getPath(effective, path);
}

function withState(state, changes) {
    return Object.assign({}, state, changes, { lastError: changes.lastError === undefined ? "" : changes.lastError });
}

// Sets a settings value. A value equal to the default (or "" for a priority, null for an
// optional timeout) removes the key, so the file keeps following future defaults.
export function setSetting(state, path, value) {
    const doc = clone(state.doc);
    const def = settingDefault(path);
    if (value === undefined || equal(value, def) || (def === "" && value === "") || (def === null && value === null))
        deletePathIn(doc, path);
    else
        setPathIn(doc, path, clone(value));
    return withState(state, { doc: doc });
}

// Removes settings paths (back to their defaults).
export function resetSettings(state, paths) {
    const doc = clone(state.doc);
    for (let i = 0; i < paths.length; i++)
        deletePathIn(doc, paths[i]);
    return withState(state, { doc: doc });
}

export function isSettingDefault(state, path) {
    return getPath(state.doc, path) === undefined;
}

// ---------------------------------------------------------------------------------------------
// Tokens

// {flat, base, parent, overridden, editable, presetId, error}: flat = what the island shows
// (preset + settings overrides, "auto" kept), base = the preset alone, parent = the values the
// preset's own tokens are compared with.
export function tokenValues(state) {
    const id = activePresetId(state);
    const r = presetFlat(state, id);
    if (!r.ok)
        return { ok: false, error: r.error, presetId: id, flat: Tokens.builtinFlat(Tokens.DEFAULT_PRESET),
                 base: Tokens.builtinFlat(Tokens.DEFAULT_PRESET), parent: Tokens.builtinFlat(Tokens.DEFAULT_PRESET),
                 overridden: [] };
    const overrides = isObject(state.doc.tokenOverrides) ? state.doc.tokenOverrides : {};
    const w = [];
    const flat = Tokens.applyTokens(r.flat, overrides, w, "tokenOverrides");
    const p = parentFlat(state, id);
    return { ok: true, presetId: id, flat: flat, base: r.flat, parent: p.ok ? p.flat : r.flat,
             overridden: Object.keys(Tokens.flatten(overrides)), builtin: isBuiltin(state, id) };
}

function uniqueId(state, base) {
    let b = String(base).toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/^-+|-+$/g, "");
    if (b === "")
        b = "preset";
    if (b.length > 36)
        b = b.substr(0, 36).replace(/-+$/, "");
    const taken = function (id) {
        return !!state.builtins[id] || !!state.user[id] || !!state.savedUser[id] || Tokens.isBuiltin(id);
    };
    if (!taken(b))
        return b;
    let n = 2;
    while (taken(b + "-" + n))
        n++;
    return b + "-" + n;
}

// A file name in presets/ for a new preset that no existing file uses.
export function newFileName(state, id) {
    const used = {};
    const all = [state.user, state.savedUser];
    for (let k = 0; k < all.length; k++) {
        const ids = Object.keys(all[k]);
        for (let i = 0; i < ids.length; i++)
            if (all[k][ids[i]].file)
                used[all[k][ids[i]].file] = true;
    }
    for (let i = 0; i < state.presetErrors.length; i++)
        used[state.presetErrors[i].file] = true;
    let name = id + ".json";
    let n = 2;
    while (used[name])
        name = id + "-" + (n++) + ".json";
    return name;
}

// Sets a token of the active look. Returns the new state; an invalid value leaves the state
// unchanged with lastError set.
export function setToken(state, path, value) {
    const tv = tokenValues(state);
    const springs = path === "motion.springs" ? null : Object.keys(tv.flat["motion.springs"] || Tokens.DEFAULT_SPRINGS);
    const v = Tokens.validateToken(path, value, springs);
    if (!v.ok)
        return Object.assign({}, state, { lastError: qsTr("invalid value for %1").arg(path) });

    // 1. A token overridden in settings.json is edited there.
    if (tv.overridden.indexOf(path) >= 0) {
        const doc = clone(state.doc);
        const flatOverrides = Tokens.flatten(doc.tokenOverrides || {});
        if (equal(v.value, tv.base[path]))
            delete flatOverrides[path];
        else
            flatOverrides[path] = v.value;
        doc.tokenOverrides = Tokens.unflatten(flatOverrides);
        return withState(state, { doc: doc });
    }

    // 2. The preset layer; a read-only preset gets a user copy first.
    let next = state;
    let id = tv.presetId;
    if (!next.user[id]) {
        if (equal(v.value, tv.flat[path]))
            return state;
        const copyId = uniqueId(next, id + "-custom");
        const name = sanitizeName(qsTr("%1 (custom)").arg(presetName(next, id)), MAX_NAME);
        const doc = { schemaVersion: Schema.SCHEMA_VERSION, id: copyId, name: name, description: "",
                      "extends": id, tokens: {} };
        const user = Object.assign({}, next.user);
        user[copyId] = { file: "", doc: doc };
        const settings = clone(next.doc);
        settings.preset = copyId;
        next = withState(next, { user: user, doc: settings, autoCopies: next.autoCopies.concat([copyId]) });
        id = copyId;
    }
    const p = parentFlat(next, id);
    const entry = next.user[id];
    const own = Tokens.flatten(entry.doc.tokens || {});
    if (p.ok && equal(v.value, p.flat[path]))
        delete own[path];
    else
        own[path] = v.value;
    const user = Object.assign({}, next.user);
    user[id] = { file: entry.file, doc: Object.assign({}, entry.doc, { tokens: Tokens.unflatten(own) }) };
    return withState(next, { user: user });
}

// Puts tokens back to the preset's parent (user preset) and drops their settings overrides.
export function resetTokens(state, paths) {
    const doc = clone(state.doc);
    let user = state.user;
    if (isObject(doc.tokenOverrides)) {
        const o = Tokens.flatten(doc.tokenOverrides);
        for (let i = 0; i < paths.length; i++)
            delete o[paths[i]];
        doc.tokenOverrides = Tokens.unflatten(o);
    }
    const id = activePresetId(state);
    if (state.user[id]) {
        const own = Tokens.flatten(state.user[id].doc.tokens || {});
        for (let i = 0; i < paths.length; i++)
            delete own[paths[i]];
        user = Object.assign({}, state.user);
        user[id] = { file: state.user[id].file, doc: Object.assign({}, state.user[id].doc, { tokens: Tokens.unflatten(own) }) };
    }
    return withState(state, { doc: doc, user: user });
}

export function isTokenDefault(state, tv, path) {
    return tv.overridden.indexOf(path) < 0 && equal(tv.flat[path], tv.parent[path]);
}

export function clearOverrides(state) {
    const doc = clone(state.doc);
    delete doc.tokenOverrides;
    return withState(state, { doc: doc });
}

export function selectPreset(state, id) {
    if (!presetDoc(state, id))
        return Object.assign({}, state, { lastError: qsTr("unknown preset %1").arg(id) });
    return setSetting(state, "preset", id);
}

// ---------------------------------------------------------------------------------------------
// Apply

// The working copy without copies of built-ins that ended up unchanged.
function pruneAutoCopies(state) {
    let doc = state.doc;
    const user = Object.assign({}, state.user);
    const kept = [];
    for (let i = 0; i < state.autoCopies.length; i++) {
        const id = state.autoCopies[i];
        const e = user[id];
        if (!e)
            continue;
        if (Object.keys(Tokens.flatten(e.doc.tokens || {})).length === 0) {
            delete user[id];
            if (doc.preset === id) {
                doc = clone(doc);
                doc.preset = e.doc["extends"];
                if (equal(doc.preset, settingDefault("preset")))
                    delete doc.preset;
            }
        } else {
            kept.push(id);
        }
    }
    return Object.assign({}, state, { doc: doc, user: user, autoCopies: kept });
}

export function isDirty(state) {
    const s = pruneAutoCopies(state);
    if (s.settingsError !== "" && Object.keys(s.doc).length > 1)
        return true;
    if (!equal(s.doc, s.savedDoc))
        return true;
    const ids = Object.keys(s.user).concat(Object.keys(s.savedUser));
    for (let i = 0; i < ids.length; i++) {
        const a = s.user[ids[i]], b = s.savedUser[ids[i]];
        if (!a || !b || !equal(a.doc, b.doc))
            return true;
    }
    return false;
}

// What Apply writes: {settingsText|null, writes: [{id, file, text}], removes: [file],
// startup: {autostart?, dbusActivation?}, state} — `state` is the state after a successful write.
export function planSave(state) {
    const s = pruneAutoCopies(state);
    const writes = [];
    const removes = [];
    const user = {};
    const ids = Object.keys(s.user);
    for (let i = 0; i < ids.length; i++) {
        const e = s.user[ids[i]];
        const file = e.file || newFileName(s, ids[i]);
        user[ids[i]] = { file: file, doc: e.doc };
        const saved = s.savedUser[ids[i]];
        if (!saved || !equal(saved.doc, e.doc))
            writes.push({ id: ids[i], file: file, text: serializePreset(e.doc) });
    }
    const savedIds = Object.keys(s.savedUser);
    for (let i = 0; i < savedIds.length; i++)
        if (!s.user[savedIds[i]])
            removes.push(s.savedUser[savedIds[i]].file);
    const settingsChanged = !equal(s.doc, s.savedDoc) || s.settingsError !== "";
    const startup = {};
    if (settingsChanged) {
        const before = effectiveSettings({ doc: s.savedDoc }).value.startup;
        const after = effectiveSettings(s).value.startup;
        if (before.autostart !== after.autostart)
            startup.autostart = after.autostart;
        if (before.dbusActivation !== after.dbusActivation)
            startup.dbusActivation = after.dbusActivation;
    }
    const done = Object.assign({}, s, { user: user, savedUser: clone(user), savedDoc: clone(s.doc),
                                        settingsError: "", autoCopies: [], lastError: "" });
    return { settingsText: settingsChanged ? serialize(s.doc) : null, writes: writes, removes: removes,
             startup: startup, state: done };
}

// Discards every pending edit.
export function revert(state) {
    return Object.assign({}, state, { doc: clone(state.savedDoc), user: clone(state.savedUser), autoCopies: [],
                                      lastError: "" });
}

// Factory settings: {settingsText, removes, startup, state}; with deleteUserPresets every user
// preset file is removed as well.
export function factoryReset(state, deleteUserPresets) {
    const doc = { schemaVersion: Schema.SCHEMA_VERSION };
    const removes = [];
    let user = clone(state.savedUser);
    if (deleteUserPresets) {
        const ids = Object.keys(state.savedUser);
        for (let i = 0; i < ids.length; i++)
            removes.push(state.savedUser[ids[i]].file);
        user = {};
    }
    const done = Object.assign({}, state, { doc: doc, savedDoc: clone(doc), user: user, savedUser: clone(user),
                                            settingsError: "", autoCopies: [], lastError: "" });
    return { settingsText: serialize(doc), removes: removes, startup: { autostart: true, dbusActivation: true },
             state: done };
}

// ---------------------------------------------------------------------------------------------
// Preset files (written at once by the caller; then committed with presetWritten/presetRemoved)

// Import: validated, migrated, renamed when the id is taken; its chain must
// resolve. Returns {ok, id, file, text, doc, warnings} or {ok: false, error}.
export function importPreset(state, text) {
    const taken = Object.keys(state.builtins).concat(Object.keys(state.user)).concat(Object.keys(state.savedUser));
    const r = Schema.importPreset(String(text), taken);
    if (!r.ok)
        return { ok: false, error: r.error };
    const docs = chainDocs(state);
    docs[r.value.id] = r.value;
    const c = Tokens.resolveChain(r.value.id, docs);
    if (!c.ok)
        return { ok: false, error: c.error };
    return { ok: true, id: r.value.id, file: newFileName(state, r.value.id), doc: r.value,
             text: serializePreset(r.value), warnings: r.warnings.concat(c.warnings) };
}

// A self-contained copy: of a built-in it extends the built-in, of a user preset it copies its
// parent and tokens (pending edits included).
export function duplicatePreset(state, id) {
    const src = presetDoc(state, id);
    if (!src)
        return { ok: false, error: qsTr("unknown preset %1").arg(id) };
    const newId = uniqueId(state, id.replace(/-copy(-\d+)?$/, "") + "-copy");
    const name = sanitizeName(qsTr("%1 (copy)").arg(src.name || id), MAX_NAME);
    const user = !!state.user[id];
    const doc = { schemaVersion: Schema.SCHEMA_VERSION, id: newId, name: name, description: src.description || "",
                  "extends": user ? (src["extends"] === undefined ? "classic" : src["extends"]) : id,
                  tokens: user ? clone(src.tokens || {}) : {} };
    return { ok: true, id: newId, file: newFileName(state, newId), doc: doc, text: serializePreset(doc) };
}

// Renames a user preset on disk (the saved document with the new name; pending token edits stay
// pending). Returns {ok, id, file, doc, text} (doc: the saved document) or {ok: false, error}.
export function renamePreset(state, id, name) {
    const e = state.user[id];
    if (!e)
        return { ok: false, error: qsTr("only user presets can be renamed") };
    const clean = sanitizeName(name, MAX_NAME).trim();
    if (clean === "")
        return { ok: false, error: qsTr("the name is empty") };
    const saved = state.savedUser[id];
    if (!saved)
        return { ok: true, id: id, file: "", doc: null, text: "", name: clean };
    const doc = Object.assign({}, saved.doc, { name: clean });
    return { ok: true, id: id, file: saved.file, doc: doc, text: serializePreset(doc), name: clean };
}

// Whether a user preset can be deleted: not while the island uses it or another preset
// extends it. {ok, reason}
export function canDeletePreset(state, id) {
    if (!state.user[id])
        return { ok: false, reason: "builtin" };
    const used = effectiveSettings({ doc: state.savedDoc }).value.preset;
    if (used === id || activePresetId(state) === id)
        return { ok: false, reason: "active" };
    const ids = Object.keys(state.user);
    for (let i = 0; i < ids.length; i++)
        if (ids[i] !== id && state.user[ids[i]].doc["extends"] === id)
            return { ok: false, reason: "parent", child: ids[i] };
    return { ok: true, reason: "" };
}

// After a preset file was written (import, duplicate): saved and working copy have it.
export function presetWritten(state, id, file, doc) {
    const user = Object.assign({}, state.user);
    const savedUser = Object.assign({}, state.savedUser);
    savedUser[id] = { file: file, doc: clone(doc) };
    if (user[id])
        user[id] = { file: file, doc: Object.assign({}, user[id].doc, { name: doc.name }) };
    else
        user[id] = { file: file, doc: clone(doc) };
    return withState(state, { user: user, savedUser: savedUser });
}

// After a rename of a preset not saved yet (an automatic copy): only the working copy changes.
export function presetRenamedPending(state, id, name) {
    if (!state.user[id])
        return state;
    const user = Object.assign({}, state.user);
    user[id] = { file: user[id].file, doc: Object.assign({}, user[id].doc, { name: name }) };
    return withState(state, { user: user });
}

export function presetRemoved(state, id) {
    const user = Object.assign({}, state.user);
    const savedUser = Object.assign({}, state.savedUser);
    delete user[id];
    delete savedUser[id];
    return withState(state, { user: user, savedUser: savedUser,
                              autoCopies: state.autoCopies.filter(function (x) { return x !== id; }) });
}

// Export: the fully resolved token set, "auto" kept, "extends": null; with
// `withOverrides` the settings overrides are baked in (the look exactly as shown).
// Returns {ok, text, fileName} or {ok: false, error}.
export function exportPreset(state, id, withOverrides) {
    const r = presetFlat(state, id);
    if (!r.ok)
        return { ok: false, error: r.error };
    let flat = r.flat;
    if (withOverrides && isObject(state.doc.tokenOverrides))
        flat = Tokens.applyTokens(flat, state.doc.tokenOverrides, [], "tokenOverrides");
    const src = presetDoc(state, id);
    const doc = { schemaVersion: Schema.SCHEMA_VERSION, id: id, name: src && src.name ? src.name : id,
                  description: src && src.description ? src.description : "", "extends": null,
                  tokens: Tokens.unflatten(flat) };
    return { ok: true, text: serializePreset(doc), fileName: id + ".json" };
}

// ---------------------------------------------------------------------------------------------
// Value helpers for the pages

// "5, 15, 25" → {ok, value: [5, 15, 25]} within [min, max], at most maxCount numbers.
export function parseNumbers(text, min, max, maxCount) {
    const parts = String(text).split(/[\s,;]+/).filter(function (s) { return s !== ""; });
    if (parts.length === 0 || parts.length > maxCount)
        return { ok: false };
    const out = [];
    for (let i = 0; i < parts.length; i++) {
        const n = Number(parts[i]);
        if (!Number.isFinite(n) || n < min || n > max)
            return { ok: false };
        out.push(n);
    }
    return { ok: true, value: out };
}

export function formatNumbers(list) {
    return Array.isArray(list) ? list.join(", ") : "";
}

// One entry per line, trimmed, empty lines and duplicates dropped, at most maxCount.
export function parseLines(text, maxCount) {
    const out = [];
    const lines = String(text).split("\n");
    for (let i = 0; i < lines.length; i++) {
        const l = lines[i].trim();
        if (l !== "" && out.indexOf(l) < 0)
            out.push(l);
    }
    return out.slice(0, maxCount);
}

// Moves entry `index` of a kind order (entries are kinds or groups of kinds of equal
// rank) by `delta` places.
export function moveKindOrder(order, index, delta) {
    const out = clone(order);
    const to = index + delta;
    if (index < 0 || index >= out.length || to < 0 || to >= out.length)
        return out;
    const e = out.splice(index, 1)[0];
    out.splice(to, 0, e);
    return out;
}

// Splits a group entry of a kind order into single kinds, or joins an entry with the next one
// (equal rank).
export function toggleKindGroup(order, index) {
    const out = clone(order);
    if (index < 0 || index >= out.length)
        return out;
    if (Array.isArray(out[index])) {
        const kinds = out[index];
        out.splice.apply(out, [index, 1].concat(kinds));
        return out;
    }
    if (index + 1 >= out.length)
        return out;
    const next = out[index + 1];
    const group = [out[index]].concat(Array.isArray(next) ? next : [next]);
    out.splice(index, 2, group);
    return out;
}

// A new spring profile set with one value changed ({duration, bounce}).
export function withSpring(springs, name, key, value) {
    const out = clone(springs || Tokens.DEFAULT_SPRINGS);
    if (!out[name])
        out[name] = { duration: 0.5, bounce: 0 };
    out[name][key] = value;
    return out;
}
