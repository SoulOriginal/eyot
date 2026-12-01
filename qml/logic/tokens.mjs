// SPDX-License-Identifier: GPL-3.0-or-later
//
// Design tokens: the token table with types and the values of the
// three built-in presets, value validation, preset inheritance ("extends") and the resolution of
// "auto" from a parsed Plasma colour scheme. Pure module.
//
// A resolved token set is a nested object with the paths of the token table, for example
// tokens.shape.height, tokens.color.accent ("#aarrggbb"), tokens.edge.gradient (null or
// {angle, stops: [[position, "#aarrggbb"], ...]}), tokens.motion.springs.bouncy.duration.
// shape.radius "pill" resolves to height / 2.

export const BUILTIN_IDS = ["classic", "three-part", "glass", "clean"];
export const DEFAULT_PRESET = "three-part";
export const MAX_EXTENDS_DEPTH = 4;

const STATUS_ITEMS = ["privacy", "dnd", "battery", "layout"];
const PART_CONTENT = ["date", "time", "status", "none"];

// [path, type, classic, three-part, glass]. Types:
//   px            integer ≥ 0                  int:a:b      integer in [a, b]
//   real:a:b      number in [a, b]             bool
//   color         #rrggbb, #aarrggbb or auto   color?       colour, auto or none
//   enum:a|b|c    one of the values            string       any string ≤ 64
//   font          family name or auto          radius       px or "pill"
//   gradient      none or {angle, stops}       list:a|b     array of the values
//   springs       {name: {duration, bounce}}   profile      a spring name
//   locale        "" (the system's) or a locale name such as ru_RU
const SPEC = [
    ["shape.height", "int:16:120", 37, 34, 36],
    ["shape.radius", "radius", "pill", "pill", "pill"],
    ["shape.topMargin", "int:0:64", 6, 6, 8],
    ["shape.attached", "bool", false, false, false],
    ["shape.paddingX", "int:0:64", 12, 16, 14],
    ["shape.partGap", "int:0:64", 8, 12, 10],
    ["shape.contentInset", "int:0:32", 6, 6, 5],
    ["compact.partMinWidth", "int:0:200", 52, 52, 52],
    ["compact.maxWidth", "int:80:1200", 360, 440, 360],
    ["compact.center", "enum:none|gap|clock", "none", "clock", "none"],
    ["compact.centerGap", "int:0:120", 0, 0, 0],
    ["compact.widthStep", "int:2:64", 8, 8, 8],
    ["compact.showTitle", "bool", true, true, true],
    ["compact.showSubtitle", "bool", true, true, true],
    ["minimal.size", "int:16:120", 37, 34, 36],
    ["minimal.maxWidth", "int:16:200", 45, 42, 44],
    ["minimal.gap", "int:0:64", 6, 6, 6],
    ["expanded.width", "int:200:1200", 408, 408, 408],
    ["expanded.minHeight", "int:40:600", 84, 84, 84],
    ["expanded.maxHeight", "int:40:800", 160, 160, 160],
    ["expanded.radius", "int:0:120", 42, 28, 30],
    ["expanded.paddingX", "int:0:64", 14, 16, 20],
    ["expanded.paddingY", "int:0:64", 14, 16, 18],
    ["expanded.screenMargin", "int:0:200", 11, 11, 11],
    ["hud.width", "int:60:800", 200, 200, 200],
    ["hud.barHeight", "int:1:16", 4, 4, 4],
    ["ring.width", "int:1:12", 3, 3, 3],
    ["idle.mode", "enum:hidden|pill|clock|threePart", "hidden", "threePart", "clock"],
    ["idle.pillWidth", "int:16:800", 120, 120, 120],
    ["idle.card", "bool", true, true, true],

    ["color.background", "color", "#ff000000", "auto", "#a3181a1a"],
    ["color.foreground", "color", "#ffffffff", "auto", "#fff5f5f7"],
    ["color.foregroundDim", "color", "#99ffffff", "auto", "#ffaeaeb2"],
    ["color.accent", "color", "auto", "auto", "#ff94e2d5"],
    ["color.positive", "color", "#ff30d158", "auto", "#ff30d158"],
    ["color.negative", "color", "#ffff453a", "auto", "#ffff453a"],
    ["color.warning", "color", "#ffffd60a", "auto", "#ffffd60a"],
    ["color.micDot", "color", "#ffff9f0a", "#ffff9f0a", "#ffff9f0a"],
    ["color.cameraDot", "color", "#ff30d158", "#ff30d158", "#ff30d158"],
    ["color.screenDot", "color", "#ff0a84ff", "#ff0a84ff", "#ff0a84ff"],
    ["color.blurFallback", "color", "#ff000000", "auto", "#cc1a1c1c"],
    ["edge.width", "int:0:8", 1, 1, 1],
    ["edge.color", "color", "#0fffffff", "auto", "#29ffffff"],
    ["edge.gradient", "gradient", null, null,
     { angle: 155, stops: [[0, "#9effffff"], [0.38, "#12ffffff"], [0.62, "#08ffffff"], [1, "#42ffffff"]] }],
    ["edge.keyline", "enum:activity|none", "activity", "none", "none"],
    ["edge.highlightTop", "color?", null, "#0fffffff", "#57ffffff"],
    ["blur.enabled", "bool", false, false, true],
    ["shadow.color", "color?", null, null, "#38000000"],
    ["shadow.blur", "int:0:64", 0, 0, 30],
    ["shadow.offsetY", "int:-64:64", 0, 0, 10],

    ["font.family", "font", "auto", "auto", "auto"],
    ["font.titleSize", "int:6:48", 13, 13, 13],
    ["font.titleWeight", "int:100:900", 600, 600, 600],
    ["font.subtitleSize", "int:6:48", 12, 12, 12],
    ["font.bodySize", "int:6:48", 13, 13, 13],
    ["font.tabularDigits", "bool", true, true, true],

    ["threePart.left", "enum:" + PART_CONTENT.join("|"), "date", "date", "date"],
    ["threePart.center", "enum:" + PART_CONTENT.join("|"), "time", "time", "time"],
    ["threePart.right", "enum:" + PART_CONTENT.join("|"), "status", "status", "status"],
    ["threePart.dateFormat", "string", "ddd, d MMMM", "ddd, d MMMM", "ddd, d MMMM"],
    ["threePart.timeFormat", "string", "hh:mm", "hh:mm", "hh:mm"],
    ["threePart.locale", "locale", "", "", ""],
    ["threePart.dateSize", "int:6:48", 13, 13, 13],
    ["threePart.dateOpacity", "real:0:1", 0.75, 0.75, 0.75],
    ["threePart.timeSize", "int:6:48", 16, 16, 16],
    ["threePart.timeWeight", "int:100:900", 600, 600, 600],
    ["threePart.mirrorWidths", "bool", true, true, true],
    ["threePart.align", "enum:shape|center", "shape", "shape", "shape"],
    ["threePart.statusItems", "list:" + STATUS_ITEMS.join("|"), STATUS_ITEMS, STATUS_ITEMS, STATUS_ITEMS],

    ["media.artRadius", "int:0:64", 6, 6, 8],
    ["media.expandedArtSize", "int:16:160", 56, 56, 56],
    ["media.eqBars", "int:0:16", 4, 4, 8],
    ["media.eqBarWidth", "int:1:12", 3, 3, 3],
    ["media.eqBarGap", "int:0:12", 2, 2, 2],
    ["media.eqMaxHeight", "int:2:64", 14, 12, 18],

    ["motion.springs", "springs", null, null, null],      // filled below (same in all presets)
    ["motion.grow", "profile", "bouncy", "bouncy", "bouncy"],
    ["motion.shrink", "profile", "smooth", "smooth", "smooth"],
    ["motion.content", "profile", "smooth", "smooth", "smooth"],
    ["motion.hudInOut", "profile", "smooth", "smooth", "smooth"],
    ["motion.hudValue", "profile", "snappy", "snappy", "snappy"],
    ["motion.hover", "profile", "snappy", "snappy", "snappy"],
    ["motion.split", "profile", "bouncy", "bouncy", "bouncy"],
    ["motion.contentBlur", "int:0:64", 12, 12, 12],
    ["motion.contentScale", "real:0.5:1", 0.92, 0.92, 0.92],
    ["motion.contentDelay", "real:0:1", 0.08, 0.08, 0.08],
    ["motion.contentOutTimeScale", "real:0.1:1", 0.5, 0.5, 0.5],
    ["motion.hoverGrow", "real:0:0.1", 0.035, 0.035, 0.035],
    ["motion.pressScale", "real:0.9:1", 0.97, 0.97, 0.97],
    ["motion.gooRadius", "int:12:20", 16, 16, 16],
    ["motion.neckMinDuration", "real:0.25:0.3", 0.27, 0.27, 0.27],
    ["motion.stretchMax", "real:0:0.4", 0.25, 0.25, 0.25]
];

export const DEFAULT_SPRINGS = {
    smooth: { duration: 0.5, bounce: 0 },
    bouncy: { duration: 0.5, bounce: 0.3 },
    snappy: { duration: 0.3, bounce: 0.1 }
};

// Fallbacks for "auto" when the colour scheme does not provide a value, and the alpha that the
// resolved colour gets.
export const AUTO_RULES = {
    "color.background": { fallback: "#b80c0c0c", alpha: 0xb8 },
    "color.blurFallback": { fallback: "#e60c0c0c", alpha: 0xe6 },
    "color.foreground": { fallback: "#ffeff0f1", alpha: 0xff },
    "color.foregroundDim": { fallback: "#bfeff0f1", alpha: 0xbf },
    "color.accent": { fallback: "#ff3daee9", alpha: 0xff },
    "color.positive": { fallback: "#ff30d158", alpha: 0xff },
    "color.negative": { fallback: "#ffff453a", alpha: 0xff },
    "color.warning": { fallback: "#ffffd60a", alpha: 0xff },
    "edge.color": { fallback: "#1affffff", alpha: 0x1a },
    "font.family": { fallback: "" }
};

const SPEC_INDEX = {};
for (let i = 0; i < SPEC.length; i++) SPEC_INDEX[SPEC[i][0]] = SPEC[i];

export function tokenNames() {
    return SPEC.map(function (e) { return e[0]; });
}

export function tokenType(path) {
    const e = SPEC_INDEX[path];
    return e ? e[1] : "";
}

function deepCopy(v) {
    if (v === null || typeof v !== "object") return v;
    return JSON.parse(JSON.stringify(v));
}

// The clean preset: the three-part layout as a plain black capsule that also fits a
// top panel. Only the tokens that differ from three-part; presets/clean.json is the same set.
const CLEAN = {
    "shape.height": 28, "shape.paddingX": 12, "shape.partGap": 10, "shape.contentInset": 5,
    "compact.partMinWidth": 48, "compact.maxWidth": 400, "compact.showSubtitle": false,
    "minimal.size": 28, "minimal.maxWidth": 36,
    "expanded.width": 380, "expanded.minHeight": 76, "expanded.maxHeight": 152, "expanded.radius": 22,
    "expanded.paddingY": 14,
    "hud.width": 180, "hud.barHeight": 3, "ring.width": 2,
    "color.background": "#ff000000", "color.foreground": "#ffffffff", "color.foregroundDim": "#a6ffffff",
    "color.accent": "#ffffffff", "color.positive": "#ff30d158", "color.negative": "#ffff453a",
    "color.warning": "#ffffd60a", "color.blurFallback": "#ff000000",
    "edge.width": 0, "edge.color": "#00000000", "edge.highlightTop": null,
    "font.titleSize": 12, "font.subtitleSize": 11, "font.bodySize": 12,
    "threePart.dateSize": 12, "threePart.timeSize": 12,
    "media.artRadius": 4, "media.expandedArtSize": 52, "media.eqBars": 3, "media.eqBarWidth": 2,
    "media.eqMaxHeight": 10
};

// Flat map {path: value} of a built-in preset.
export function builtinFlat(id) {
    const col = id === "three-part" || id === "clean" ? 3 : (id === "glass" ? 4 : 2);
    const out = {};
    for (let i = 0; i < SPEC.length; i++) {
        const e = SPEC[i];
        out[e[0]] = e[0] === "motion.springs" ? deepCopy(DEFAULT_SPRINGS) : deepCopy(e[col]);
    }
    if (id === "clean") {
        for (const path of Object.keys(CLEAN))
            out[path] = deepCopy(CLEAN[path]);
    }
    return out;
}

export function isBuiltin(id) {
    return BUILTIN_IDS.indexOf(id) >= 0;
}

// Nested object → flat {path: value} for the known token paths; unknown paths are reported.
export function flatten(tokens, unknown) {
    const out = {};
    const walk = function (obj, prefix) {
        const keys = Object.keys(obj);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const path = prefix ? prefix + "." + k : k;
            const v = obj[k];
            if (SPEC_INDEX[path]) {
                out[path] = v;
            } else if (v !== null && typeof v === "object" && !Array.isArray(v)) {
                walk(v, path);
            } else if (unknown) {
                unknown.push(path);
            }
        }
    };
    if (tokens && typeof tokens === "object" && !Array.isArray(tokens)) walk(tokens, "");
    return out;
}

export function unflatten(flat) {
    const out = {};
    const keys = Object.keys(flat);
    for (let i = 0; i < keys.length; i++) {
        const parts = keys[i].split(".");
        let o = out;
        for (let j = 0; j < parts.length - 1; j++) {
            if (o[parts[j]] === undefined || o[parts[j]] === null || typeof o[parts[j]] !== "object") o[parts[j]] = {};
            o = o[parts[j]];
        }
        o[parts[parts.length - 1]] = flat[keys[i]];
    }
    return out;
}

// ---------------------------------------------------------------------------------------------
// Values

const COLOR_RE = /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/;

export function normalizeColor(s) {
    if (typeof s !== "string" || !COLOR_RE.test(s)) return null;
    const c = s.toLowerCase();
    return c.length === 7 ? "#ff" + c.slice(1) : c;
}

// Validates one token value. Returns {ok, value} with the normalised value.
export function validateToken(path, value, springNames) {
    const e = SPEC_INDEX[path];
    if (!e) return { ok: false };
    const type = e[1];
    const parts = type.split(":");
    const t = parts[0];
    const bad = { ok: false };
    switch (t) {
    case "int": {
        if (typeof value !== "number" || !Number.isFinite(value)) return bad;
        const v = Math.round(value);
        if (v < Number(parts[1]) || v > Number(parts[2])) return bad;
        return { ok: true, value: v };
    }
    case "real": {
        if (typeof value !== "number" || !Number.isFinite(value)) return bad;
        if (value < Number(parts[1]) || value > Number(parts[2])) return bad;
        return { ok: true, value: value };
    }
    case "bool":
        return typeof value === "boolean" ? { ok: true, value: value } : bad;
    case "radius":
        if (value === "pill") return { ok: true, value: "pill" };
        if (typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= 400)
            return { ok: true, value: Math.round(value) };
        return bad;
    case "color":
    case "color?": {
        if (value === "auto") return AUTO_RULES[path] ? { ok: true, value: "auto" } : bad;
        if (t === "color?" && (value === null || value === "none")) return { ok: true, value: null };
        const c = normalizeColor(value);
        return c ? { ok: true, value: c } : bad;
    }
    case "enum": {
        const allowed = parts[1].split("|");
        return (typeof value === "string" && allowed.indexOf(value) >= 0) ? { ok: true, value: value } : bad;
    }
    case "string":
        return (typeof value === "string" && value.length <= 64) ? { ok: true, value: value } : bad;
    case "locale":
        return (typeof value === "string" && (value === "" || /^[A-Za-z]{2,3}([_-][A-Za-z0-9]{2,8}){0,2}(\.[A-Za-z0-9-]{1,16})?$/.test(value)))
            ? { ok: true, value: value } : bad;
    case "font":
        return (typeof value === "string" && value.length <= 128 && !/[\x00-\x1f]/.test(value))
            ? { ok: true, value: value === "" ? "auto" : value } : bad;
    case "list": {
        const allowed = parts[1].split("|");
        if (!Array.isArray(value)) return bad;
        const out = [];
        for (let i = 0; i < value.length; i++) {
            if (typeof value[i] !== "string" || allowed.indexOf(value[i]) < 0) return bad;
            if (out.indexOf(value[i]) < 0) out.push(value[i]);
        }
        return { ok: true, value: out };
    }
    case "gradient": {
        if (value === null || value === "none") return { ok: true, value: null };
        if (typeof value !== "object" || Array.isArray(value)) return bad;
        const angle = value.angle === undefined ? 90 : value.angle;
        if (typeof angle !== "number" || !Number.isFinite(angle)) return bad;
        if (!Array.isArray(value.stops) || value.stops.length < 2 || value.stops.length > 8) return bad;
        const stops = [];
        let last = -1;
        for (let i = 0; i < value.stops.length; i++) {
            // A stop is [position, colour] or {position, color} (the form the preset files use).
            const st = value.stops[i];
            const pair = Array.isArray(st) ? (st.length === 2 ? st : null)
                       : st !== null && typeof st === "object" ? [st.position, st.color] : null;
            if (!pair) return bad;
            const pos = pair[0];
            const col = normalizeColor(pair[1]);
            if (typeof pos !== "number" || pos < 0 || pos > 1 || pos < last || !col) return bad;
            last = pos;
            stops.push([pos, col]);
        }
        return { ok: true, value: { angle: ((angle % 360) + 360) % 360, stops: stops } };
    }
    case "springs": {
        if (value === null || typeof value !== "object" || Array.isArray(value)) return bad;
        const out = {};
        const names = Object.keys(value);
        if (names.length > 16) return bad;
        for (let i = 0; i < names.length; i++) {
            const n = names[i];
            const sp = value[n];
            if (!/^[A-Za-z][A-Za-z0-9_-]{0,31}$/.test(n)) return bad;
            if (sp === null || typeof sp !== "object") return bad;
            const d = sp.duration, b = sp.bounce === undefined ? 0 : sp.bounce;
            if (typeof d !== "number" || !(d >= 0.05 && d <= 5)) return bad;
            if (typeof b !== "number" || !(b >= 0 && b < 1)) return bad;
            out[n] = { duration: d, bounce: b };
        }
        // The three standard profiles always exist.
        const std = Object.keys(DEFAULT_SPRINGS);
        for (let i = 0; i < std.length; i++)
            if (!out[std[i]]) out[std[i]] = deepCopy(DEFAULT_SPRINGS[std[i]]);
        return { ok: true, value: out };
    }
    case "profile": {
        if (typeof value !== "string") return bad;
        const names = springNames || Object.keys(DEFAULT_SPRINGS);
        return names.indexOf(value) >= 0 ? { ok: true, value: value } : bad;
    }
    }
    return bad;
}

// Applies a nested token object onto a flat base. Unknown paths and invalid values are
// reported in `warnings` and leave the base (inherited) value in place.
export function applyTokens(baseFlat, tokens, warnings, label) {
    const out = Object.assign({}, baseFlat);
    const unknown = [];
    const flat = flatten(tokens, unknown);
    for (let i = 0; i < unknown.length; i++)
        warnings.push((label ? label + ": " : "") + qsTr("unknown token %1").arg(unknown[i]));
    // Springs first: profile tokens are checked against the resulting spring names.
    if (flat["motion.springs"] !== undefined) {
        const r = validateToken("motion.springs", flat["motion.springs"]);
        if (r.ok) out["motion.springs"] = r.value;
        else warnings.push((label ? label + ": " : "") + qsTr("invalid value for %1").arg("motion.springs"));
    }
    const springNames = Object.keys(out["motion.springs"] || DEFAULT_SPRINGS);
    const keys = Object.keys(flat);
    for (let i = 0; i < keys.length; i++) {
        const path = keys[i];
        if (path === "motion.springs") continue;
        const r = validateToken(path, flat[path], springNames);
        if (r.ok) out[path] = r.value;
        else warnings.push((label ? label + ": " : "") + qsTr("invalid value for %1").arg(path));
    }
    return out;
}

// ---------------------------------------------------------------------------------------------
// Presets

// Resolves the inheritance chain of `id` to a flat token map (without "auto" resolution).
//   presets: {id: presetDocument} of user presets (already structurally validated).
// Returns {ok, flat, chain, warnings} or {ok: false, error}.
export function resolveChain(id, presets) {
    const warnings = [];
    const chain = [];
    let cur = id;
    const user = presets || {};
    while (true) {
        if (chain.indexOf(cur) >= 0) return { ok: false, error: qsTr("extends forms a cycle: %1").arg(chain.concat(cur).join(" → ")) };
        chain.push(cur);
        if (isBuiltin(cur)) break;                       // built-in ids are reserved
        const doc = user[cur];
        if (!doc) return { ok: false, error: qsTr("unknown preset %1").arg(cur) };
        const parent = doc.extends === undefined ? "classic" : doc.extends;
        if (parent === null) {
            chain.push(null);
            break;
        }
        if (chain.length > MAX_EXTENDS_DEPTH)
            return { ok: false, error: qsTr("extends chain deeper than %1").arg(MAX_EXTENDS_DEPTH) };
        cur = parent;
    }
    // Base: the built-in at the end of the chain (or classic for "extends": null).
    const last = chain[chain.length - 1];
    let flat = builtinFlat(last === null ? "classic" : last);
    for (let i = chain.length - 2; i >= 0; i--) {
        const doc = user[chain[i]];
        if (doc) flat = applyTokens(flat, doc.tokens || {}, warnings, chain[i]);
    }
    return { ok: true, flat: flat, chain: chain.filter(function (c) { return c !== null; }), warnings: warnings };
}

// ---------------------------------------------------------------------------------------------
// "auto"

// Parses a KDE colour value ("r,g,b", "r,g,b,a" or "#rrggbb") into {r, g, b} or null.
export function parseSchemeColor(v) {
    if (typeof v !== "string") return null;
    const s = v.trim();
    if (s.charAt(0) === "#") {
        const c = normalizeColor(s);
        if (!c) return null;
        return { r: parseInt(c.substr(3, 2), 16), g: parseInt(c.substr(5, 2), 16), b: parseInt(c.substr(7, 2), 16) };
    }
    const p = s.split(",");
    if (p.length < 3 || p.length > 4) return null;
    const n = [];
    for (let i = 0; i < 3; i++) {
        const x = Number(p[i]);
        if (!Number.isInteger(x) || x < 0 || x > 255) return null;
        n.push(x);
    }
    return { r: n[0], g: n[1], b: n[2] };
}

function hex2(n) {
    const s = Math.max(0, Math.min(255, Math.round(n))).toString(16);
    return s.length < 2 ? "0" + s : s;
}

export function rgbaString(c, alpha) {
    return "#" + hex2(alpha) + hex2(c.r) + hex2(c.g) + hex2(c.b);
}

function schemeValue(scheme, group, key) {
    const g = scheme && scheme[group];
    return g ? parseSchemeColor(g[key]) : null;
}

function firstScheme(scheme, groups, key) {
    for (let i = 0; i < groups.length; i++) {
        const c = schemeValue(scheme, groups[i], key);
        if (c) return c;
    }
    return null;
}

// The scheme colour behind each auto colour token, or null.
function autoSource(path, scheme) {
    switch (path) {
    case "color.background":
    case "color.blurFallback":
        return firstScheme(scheme, ["Colors:Header", "Colors:Window"], "BackgroundNormal");
    case "color.foreground":
    case "color.foregroundDim":
    case "edge.color":
        return firstScheme(scheme, ["Colors:Header", "Colors:Window"], "ForegroundNormal");
    case "color.accent":
        return schemeValue(scheme, "General", "AccentColor") ||
               schemeValue(scheme, "Colors:Selection", "BackgroundNormal");
    case "color.positive":
        return schemeValue(scheme, "Colors:Window", "ForegroundPositive");
    case "color.negative":
        return schemeValue(scheme, "Colors:Window", "ForegroundNegative");
    case "color.warning":
        return schemeValue(scheme, "Colors:Window", "ForegroundNeutral");
    }
    return null;
}

// "Noto Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1" → "Noto Sans".
export function fontFamily(fontValue) {
    if (typeof fontValue !== "string") return "";
    const name = fontValue.split(",")[0].trim();
    return /[\x00-\x1f]/.test(name) ? "" : name;
}

// Resolves "auto" in a flat token map. scheme = parsed kdeglobals groups:
//   {"Colors:Header": {BackgroundNormal, ForegroundNormal}, "Colors:Window": {...},
//    "Colors:Selection": {BackgroundNormal}, "General": {AccentColor, font}}
// Returns {flat, auto: [paths that were auto]}.
export function resolveAuto(flat, scheme) {
    const out = Object.assign({}, flat);
    const auto = [];
    const keys = Object.keys(AUTO_RULES);
    for (let i = 0; i < keys.length; i++) {
        const path = keys[i];
        if (out[path] !== "auto") continue;
        auto.push(path);
        const rule = AUTO_RULES[path];
        if (path === "font.family") {
            out[path] = fontFamily(scheme && scheme.General ? scheme.General.font : "") || rule.fallback;
            continue;
        }
        const c = autoSource(path, scheme);
        out[path] = c ? rgbaString(c, rule.alpha) : rule.fallback;
    }
    return { flat: out, auto: auto };
}

// Final step for consumers: nested object with "pill" resolved and the gradient fallback kept.
export function finalize(flat) {
    const out = Object.assign({}, flat);
    if (out["shape.radius"] === "pill") out["shape.radius"] = out["shape.height"] / 2;
    out["shape.radius"] = Math.min(out["shape.radius"], out["shape.height"] / 2);
    if (out["shape.attached"]) out["shape.topMargin"] = 0;
    if (out["minimal.maxWidth"] < out["minimal.size"]) out["minimal.maxWidth"] = out["minimal.size"];
    if (out["expanded.maxHeight"] < out["expanded.minHeight"]) out["expanded.maxHeight"] = out["expanded.minHeight"];
    return unflatten(out);
}

// One call for the host: preset id + user presets + settings overrides + scheme → tokens.
// Returns {ok, tokens, presetId, chain, auto, warnings} or {ok: false, error}.
export function resolveTokens(presetId, presets, overrides, scheme) {
    const id = typeof presetId === "string" && presetId !== "" ? presetId : DEFAULT_PRESET;
    const r = resolveChain(id, presets);
    if (!r.ok) return r;
    const warnings = r.warnings.slice();
    let flat = r.flat;
    if (overrides && typeof overrides === "object") flat = applyTokens(flat, overrides, warnings, "tokenOverrides");
    const a = resolveAuto(flat, scheme);
    return { ok: true, tokens: finalize(a.flat), presetId: id, chain: r.chain, auto: a.auto, warnings: warnings };
}

// Export: the fully resolved token set with "auto" kept as "auto" and "extends": null.
export function exportPreset(id, name, description, presets, schemaVersion) {
    const r = resolveChain(id, presets);
    if (!r.ok) return r;
    return {
        ok: true,
        document: {
            schemaVersion: schemaVersion,
            id: id,
            name: name,
            description: description,
            "extends": null,
            tokens: unflatten(r.flat)
        }
    };
}

// Default tokens for tests and for the model before the host has resolved a preset.
export function defaultTokens(id) {
    return finalize(resolveAuto(builtinFlat(id || DEFAULT_PRESET), null).flat);
}
