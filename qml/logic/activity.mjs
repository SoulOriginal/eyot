// SPDX-License-Identifier: GPL-3.0-or-later
//
// Activity model: constants, validation and normalisation of client dictionaries. Pure module: no Qt imports, no global
// state, no clock.
//
// normalizeActivity() turns an untrusted a{sv} (already demarshalled into plain JS values by the
// host) into a list of normalised fields, or into an InvalidArgument error. File-system checks
// (canonical path, regular file, size, content type) need the host: pass options.pathChecker.

export const KINDS = ["generic", "media", "timer", "progress", "call", "recording", "privacy",
                      "navigation", "notification", "status", "hud"];

export const PRIORITY_LEVEL = { critical: 3, high: 2, normal: 1, low: 0 };
export const PRIORITIES = ["critical", "high", "normal", "low"];

// Kind ranks, highest first; an inner array is a tie (recording = privacy).
export const DEFAULT_KIND_ORDER = ["call", ["recording", "privacy"], "timer", "navigation",
                                   "progress", "media", "notification", "status", "generic"];

export const SLOT_TYPES = ["text", "icon", "image", "progress", "ring", "countdown", "glyph", "none"];
export const GLYPHS = ["check", "cross", "dot", "play", "pause", "moon", "mic", "camera", "screen",
                       "bell", "bolt", "warning", "timer", "battery"];
export const LAYOUTS = ["standard", "media", "list"];          // "custom" and unknown → "standard"
export const REGIONS = ["leading", "trailing", "center", "bottom"];
export const ACTION_STYLES = ["default", "destructive", "toggle"];
export const END_STATUSES = ["", "success", "error", "cancelled"];
export const CLOSE_REASONS = ["ended", "dismissed", "expired", "evicted", "disconnected",
                              "replaced", "rejected"];

export const LIMITS = {
    idLength: 64,
    actionIdLength: 32,
    title: 120,
    subtitle: 240,
    body: 1000,
    slotText: 40,
    label: 32,
    actions: 3,
    regionSlots: 4,
    listLines: 6,
    iconName: 128,
    tokenMin: 16,
    tokenMax: 128,
    ttlMin: 1,
    ttlMax: 28800,          // 8 h
    dismissMax: 3600,
    durationMin: 0.5,
    durationMax: 10,
    relevance: 1e6,
    pathMax: 4096
};

export const RESERVED_PREFIX = "eyot.";
export const BUILTIN_CALLER_PREFIX = "builtin:";

// Keys a transient (Flash) ignores. Built-in transients keep the card keys.
const FLASH_IGNORED = ["actions", "defaultAction", "expanded", "timeout", "staleAfter",
                       "dismissAfterEnd", "ttl", "bound", "sticky", "alert", "token"];
const FLASH_BUILTIN_KEPT = ["actions", "defaultAction", "expanded"];
// Read-only or method-level keys: never reported as unknown.
const READ_ONLY = ["id", "created", "updated", "state"];
// Keys only built-in sources may set; for clients they are unknown keys.
// position/length: media playback in ms; maximum: the top of an over-full HUD scale
// (e.g. 1.5 for a volume that goes to 150 %); with it a built-in progress may exceed 1.
const BUILTIN_ONLY = ["playing", "expandable", "position", "length", "maximum"];
// Upper bound of a built-in progress (with `maximum`); the presenter clamps to the maximum.
const BUILTIN_PROGRESS_MAX = 10;

const ID_RE = /^[A-Za-z0-9._:-]+$/;
const ICON_NAME_RE = /^[A-Za-z0-9._-]{1,128}$/;
const COLOR_RE = /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/;

export function isBuiltinCaller(caller) {
    return typeof caller === "string" && caller.indexOf(BUILTIN_CALLER_PREFIX) === 0;
}

export function isValidId(value, maxLength) {
    const max = maxLength === undefined ? LIMITS.idLength : maxLength;
    return typeof value === "string" && value.length >= 1 && value.length <= max && ID_RE.test(value);
}

export function defaultActivity() {
    return {
        kind: "generic",
        priority: "normal",
        relevance: 0,
        title: "",
        subtitle: "",
        body: "",
        icon: "",
        image: "",
        progress: -1,
        indeterminate: false,
        accent: "auto",
        countdown: 0,
        countup: 0,
        leading: null,
        trailing: null,
        minimal: null,
        expanded: null,
        actions: [],
        defaultAction: "",
        timeout: 0,
        staleAfter: 0,
        dismissAfterEnd: 0,
        ttl: LIMITS.ttlMax,
        bound: false,
        mergeKey: "",
        sticky: false,
        private: false,
        token: "",
        playing: false,
        expandable: false,
        position: 0,
        length: 0,
        maximum: 0
    };
}

// ---------------------------------------------------------------------------------------------
// Text

function isBidiControl(cp) {
    return (cp >= 0x202A && cp <= 0x202E) || (cp >= 0x2066 && cp <= 0x2069);
}

// Approximation of "Extend" in UAX #29: code points that never start a user-perceived character.
// Good enough to never cut a combining sequence, an emoji modifier, a variation selector or a tag.
export function isGraphemeExtend(cp) {
    if (cp < 0x0300) return false;
    if (cp <= 0x036F) return true;                                    // combining diacritics
    if (cp >= 0x0483 && cp <= 0x0489) return true;                    // Cyrillic
    if (cp >= 0x0591 && cp <= 0x05C7) return cp !== 0x05BE && cp !== 0x05C0 && cp !== 0x05C3 &&
                                             cp !== 0x05C6;           // Hebrew points
    if ((cp >= 0x0610 && cp <= 0x061A) || (cp >= 0x064B && cp <= 0x065F) || cp === 0x0670 ||
        (cp >= 0x06D6 && cp <= 0x06DC) || (cp >= 0x06DF && cp <= 0x06E4) ||
        (cp >= 0x06E7 && cp <= 0x06E8) || (cp >= 0x06EA && cp <= 0x06ED)) return true; // Arabic
    if (cp >= 0x0900 && cp <= 0x0DFF) {                               // Indic blocks
        const o = cp & 0x7F;
        return o <= 0x03 || (o >= 0x3A && o <= 0x4F && o !== 0x3D) || (o >= 0x51 && o <= 0x57) ||
               (o >= 0x62 && o <= 0x63);
    }
    if (cp === 0x0E31 || (cp >= 0x0E34 && cp <= 0x0E3A) || (cp >= 0x0E47 && cp <= 0x0E4E)) return true;
    if ((cp >= 0x1AB0 && cp <= 0x1AFF) || (cp >= 0x1DC0 && cp <= 0x1DFF)) return true;
    if (cp === 0x200C || cp === 0x200D) return true;                  // ZWNJ, ZWJ
    if (cp >= 0x20D0 && cp <= 0x20FF) return true;
    if (cp >= 0x3099 && cp <= 0x309A) return true;
    if ((cp >= 0xFE00 && cp <= 0xFE0F) || (cp >= 0xFE20 && cp <= 0xFE2F)) return true;
    if (cp >= 0x1F3FB && cp <= 0x1F3FF) return true;                  // emoji modifiers
    if (cp >= 0xE0020 && cp <= 0xE007F) return true;                  // tags
    if (cp >= 0xE0100 && cp <= 0xE01EF) return true;                  // variation selectors
    return false;
}

function isRegionalIndicator(cp) {
    return cp >= 0x1F1E6 && cp <= 0x1F1FF;
}

// Splits into approximate grapheme clusters; each cluster is an array of code point strings.
export function graphemes(text) {
    const clusters = [];
    let prev = -1;
    let riOpen = false;
    for (const ch of text) {
        const cp = ch.codePointAt(0);
        const last = clusters.length ? clusters[clusters.length - 1] : null;
        let join = false;
        if (last) {
            if (isGraphemeExtend(cp)) join = true;
            else if (prev === 0x200D) join = true;                    // ZWJ sequence
            else if (isRegionalIndicator(cp) && riOpen) join = true;  // second half of a flag
        }
        if (join) {
            last.push(ch);
            riOpen = false;
        } else {
            clusters.push([ch]);
            riOpen = isRegionalIndicator(cp);
        }
        prev = cp;
    }
    return clusters;
}

export function codePointLength(text) {
    let n = 0;
    for (const ch of text) n++;
    return n;
}

// Truncates to at most `max` code points (the ellipsis included) at a grapheme boundary.
export function truncateText(text, max) {
    if (codePointLength(text) <= max) return text;
    if (max <= 0) return "";
    const clusters = graphemes(text);
    let out = "";
    let used = 0;
    for (let i = 0; i < clusters.length; i++) {
        const c = clusters[i];
        if (used + c.length > max - 1) break;
        out += c.join("");
        used += c.length;
    }
    out = out.replace(/\s+$/, "");
    return out + "…";
}

// Removes C0/C1 controls (line feeds kept when multiline; in single-line text line breaks and
// tabs become spaces so words do not run together), bidi overrides and isolates, replaces lone
// surrogates, NFC-normalises and truncates at a grapheme boundary.
export function sanitizeText(value, maxLength, multiline) {
    const s = String(value).replace(/\r\n?/g, "\n");
    let out = "";
    for (const ch of s) {
        const cp = ch.codePointAt(0);
        if (cp === 0x0A) {
            out += multiline ? "\n" : " ";
            continue;
        }
        if (cp === 0x09) {
            out += " ";
            continue;
        }
        if (cp < 0x20 || (cp >= 0x7F && cp <= 0x9F)) continue;
        if (isBidiControl(cp)) continue;
        if (cp >= 0xD800 && cp <= 0xDFFF) {
            out += "\uFFFD";
            continue;
        }
        out += ch;
    }
    out = out.normalize("NFC");
    return maxLength === undefined ? out : truncateText(out, maxLength);
}

// ---------------------------------------------------------------------------------------------
// Paths (lexical part)

// Lexically normalises an absolute path and refuses /proc, /sys and /dev. Returns "" if unusable.
// Canonicalisation (symlinks), the regular-file, size and content checks belong to the host.
export function lexicalPath(path) {
    if (typeof path !== "string" || path.length === 0 || path.length > LIMITS.pathMax) return "";
    if (path.charAt(0) !== "/") return "";
    for (let i = 0; i < path.length; i++) {
        const c = path.charCodeAt(i);
        if (c < 0x20 || c === 0x7F) return "";
    }
    const parts = [];
    const raw = path.split("/");
    for (let i = 0; i < raw.length; i++) {
        const p = raw[i];
        if (p === "" || p === ".") continue;
        if (p === "..") {
            parts.pop();
            continue;
        }
        parts.push(p);
    }
    if (parts.length === 0) return "";
    const top = parts[0];
    if (top === "proc" || top === "sys" || top === "dev") return "";
    return "/" + parts.join("/");
}

// ---------------------------------------------------------------------------------------------
// Normalisation

function Invalid(message) {
    this.message = message;
}

function fail(key, message) {
    throw new Invalid(key + ": " + message);
}

function isMap(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

function str(key, v) {
    if (typeof v !== "string") fail(key, "expected a string");
    return v;
}

function bool(key, v) {
    if (typeof v !== "boolean") fail(key, "expected a boolean");
    return v;
}

function num(key, v) {
    if (typeof v !== "number") fail(key, "expected a number");
    if (!Number.isFinite(v)) fail(key, "not a finite number");
    return v;
}

function duration(key, v) {
    const n = num(key, v);
    if (n < 0) fail(key, "negative duration");
    return n;
}

function clamp(v, lo, hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

function color(key, v) {
    const s = str(key, v);
    if (s === "" || s === "auto") return "auto";
    if (!COLOR_RE.test(s)) fail(key, "expected #rrggbb, #aarrggbb or auto");
    return s.toLowerCase();
}

function checkFile(key, path, what, options) {
    const lex = lexicalPath(path);
    if (lex === "") fail(key, "unusable " + what + " path");
    if (options.pathChecker) {
        let checked = "";
        try {
            checked = options.pathChecker(lex, what);
        } catch (e) {
            checked = "";
        }
        if (typeof checked !== "string" || checked === "") fail(key, "unusable " + what + " path");
        return checked;
    }
    return lex;
}

function icon(key, v, options) {
    const s = str(key, v);
    if (s === "") return "";
    if (s.charAt(0) === "/") return checkFile(key, s, "icon", options);
    if (!ICON_NAME_RE.test(s)) fail(key, "expected an icon name or an absolute path");
    return s;
}

function image(key, v, options) {
    const s = str(key, v);
    if (s === "") return "";
    if (s.charAt(0) !== "/") fail(key, "expected an absolute path");
    return checkFile(key, s, "image", options);
}

function timestamp(key, v) {
    const n = num(key, v);
    if (n < 0) fail(key, "negative time");
    return Math.round(n);
}

function optionalId(key, v, maxLength) {
    const s = str(key, v);
    if (s === "") return "";
    if (!isValidId(s, maxLength)) fail(key, "invalid identifier");
    return s;
}

function normSlot(key, v, options, ignored) {
    if (!isMap(v)) fail(key, "expected a dictionary");
    const keys = Object.keys(v);
    if (keys.length === 0) return null;                  // empty map: derived
    const type = str(key + ".type", v.type);
    if (SLOT_TYPES.indexOf(type) < 0) fail(key + ".type", "unknown slot type");
    const slot = { type: type, value: null, color: "auto" };
    if (v.color !== undefined) slot.color = color(key + ".color", v.color);
    const has = v.value !== undefined;
    switch (type) {
    case "text":
        slot.value = has ? sanitizeText(str(key + ".value", v.value), LIMITS.slotText, false) : "";
        break;
    case "icon":
        if (!has) fail(key + ".value", "missing");
        slot.value = icon(key + ".value", v.value, options);
        if (slot.value === "") fail(key + ".value", "missing");
        break;
    case "image":
        if (!has) fail(key + ".value", "missing");
        slot.value = image(key + ".value", v.value, options);
        if (slot.value === "") fail(key + ".value", "missing");
        break;
    case "progress":
    case "ring":
        slot.value = has ? clamp(num(key + ".value", v.value), 0, 1) : 0;
        break;
    case "countdown":
        if (!has) fail(key + ".value", "missing");
        slot.value = timestamp(key + ".value", v.value);
        break;
    case "glyph":
        slot.value = str(key + ".value", v.value);
        if (GLYPHS.indexOf(slot.value) < 0) fail(key + ".value", "unknown glyph");
        break;
    default:
        slot.value = null;
    }
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k !== "type" && k !== "value" && k !== "color") ignored.push(key + "." + k);
    }
    return slot;
}

function normRegion(key, v, max, options, ignored) {
    if (Array.isArray(v)) {
        if (v.length > max) fail(key, "more than " + max + " slots");
        const out = [];
        for (let i = 0; i < v.length; i++) {
            const s = normSlot(key + "[" + i + "]", v[i], options, ignored);
            if (s) out.push(s);
        }
        return out.length ? out : null;
    }
    const s = normSlot(key, v, options, ignored);
    return s ? [s] : null;
}

function normExpanded(key, v, options, ignored) {
    if (!isMap(v)) fail(key, "expected a dictionary");
    const keys = Object.keys(v);
    if (keys.length === 0) return null;
    let layout = "standard";
    if (v.layout !== undefined) {
        const l = str(key + ".layout", v.layout);
        if (LAYOUTS.indexOf(l) >= 0) layout = l;
        else if (l !== "" && l !== "custom") ignored.push(key + ".layout=" + l);
    }
    const out = { layout: layout, leading: null, trailing: null, center: null, bottom: null };
    for (let i = 0; i < REGIONS.length; i++) {
        const r = REGIONS[i];
        if (v[r] === undefined) continue;
        const max = (layout === "list" && r === "center") ? LIMITS.listLines : LIMITS.regionSlots;
        out[r] = normRegion(key + "." + r, v[r], max, options, ignored);
    }
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k !== "layout" && REGIONS.indexOf(k) < 0) ignored.push(key + "." + k);
    }
    return out;
}

function normActions(key, v, options, ignored) {
    if (!Array.isArray(v)) fail(key, "expected an array of dictionaries");
    if (v.length > LIMITS.actions) fail(key, "more than " + LIMITS.actions + " actions");
    const out = [];
    const seen = {};
    for (let i = 0; i < v.length; i++) {
        const k = key + "[" + i + "]";
        const a = v[i];
        if (!isMap(a)) fail(k, "expected a dictionary");
        if (!isValidId(a.id, LIMITS.actionIdLength)) fail(k + ".id", "invalid action id");
        if (seen[a.id]) fail(k + ".id", "duplicate action id");
        seen[a.id] = true;
        const action = { id: a.id, label: "", icon: "", style: "default", toggled: false };
        if (a.label !== undefined) action.label = sanitizeText(str(k + ".label", a.label), LIMITS.label, false);
        if (a.icon !== undefined) action.icon = icon(k + ".icon", a.icon, options);
        if (a.style !== undefined) {
            const st = str(k + ".style", a.style);
            if (st !== "" && ACTION_STYLES.indexOf(st) < 0) fail(k + ".style", "unknown style");
            action.style = st === "" ? "default" : st;
        }
        if (a.toggled !== undefined) action.toggled = bool(k + ".toggled", a.toggled);
        const ak = Object.keys(a);
        for (let j = 0; j < ak.length; j++) {
            const x = ak[j];
            if (["id", "label", "icon", "style", "toggled"].indexOf(x) < 0) ignored.push(k + "." + x);
        }
        out.push(action);
    }
    return out;
}

function normField(key, v, mode, options, ignored) {
    switch (key) {
    case "kind": {
        const k = str(key, v);
        if (k === "") return mode === "flash" ? "hud" : "generic";
        if (k === "hud" && mode !== "flash") fail(key, "hud is only accepted by Flash");
        if (KINDS.indexOf(k) < 0) {
            ignored.push("kind=" + k);
            return "generic";
        }
        return k;
    }
    case "priority": {
        const p = str(key, v);
        if (p === "") return "normal";
        if (PRIORITIES.indexOf(p) < 0) fail(key, "expected critical, high, normal or low");
        return p;
    }
    case "relevance":
        return clamp(num(key, v), -LIMITS.relevance, LIMITS.relevance);
    case "title":
        return sanitizeText(str(key, v), LIMITS.title, false);
    case "subtitle":
        return sanitizeText(str(key, v), LIMITS.subtitle, false);
    case "body":
        return sanitizeText(str(key, v), LIMITS.body, true);
    case "icon":
        return icon(key, v, options);
    case "image":
        return image(key, v, options);
    case "progress": {
        const n = num(key, v);
        const top = options && options.builtin ? BUILTIN_PROGRESS_MAX : 1;
        return n < 0 ? -1 : (n > top ? top : n);
    }
    case "position":
    case "length":
        return duration(key, v);
    case "maximum": {
        const n = num(key, v);
        if (n <= 0 || n > BUILTIN_PROGRESS_MAX) fail(key, "out of range");
        return n;
    }
    case "indeterminate":
    case "bound":
    case "sticky":
    case "private":
    case "alert":
    case "playing":
    case "expandable":
        return bool(key, v);
    case "accent":
        return color(key, v);
    case "countdown":
    case "countup":
        return timestamp(key, v);
    case "leading":
    case "trailing":
    case "minimal":
        return normSlot(key, v, options, ignored);
    case "expanded":
        return normExpanded(key, v, options, ignored);
    case "actions":
        return normActions(key, v, options, ignored);
    case "defaultAction":
        return optionalId(key, v, LIMITS.actionIdLength);
    case "timeout":
    case "staleAfter":
        return duration(key, v);
    case "dismissAfterEnd":
        return clamp(duration(key, v), 0, LIMITS.dismissMax);
    case "ttl":
        return clamp(duration(key, v), LIMITS.ttlMin, LIMITS.ttlMax);
    case "mergeKey":
        return optionalId(key, v, LIMITS.idLength);
    case "token": {
        const t = str(key, v);
        if (t === "") return "";
        if (t.length < LIMITS.tokenMin || t.length > LIMITS.tokenMax || !/^[\x20-\x7E]+$/.test(t))
            fail(key, "expected 16 to 128 printable ASCII characters");
        return t;
    }
    case "duration":
        return clamp(duration(key, v), LIMITS.durationMin, LIMITS.durationMax);
    }
    return undefined;
}

const KNOWN = ["kind", "priority", "relevance", "title", "subtitle", "body", "icon", "image",
               "progress", "indeterminate", "accent", "countdown", "countup", "leading", "trailing",
               "minimal", "expanded", "actions", "defaultAction", "timeout", "staleAfter",
               "dismissAfterEnd", "ttl", "bound", "mergeKey", "sticky", "alert", "private", "token"];

// Normalises an untrusted dictionary.
//   mode: "show" (full record with defaults), "update" / "final" (only the given keys),
//         "flash" (full transient record with defaults, kind defaults to "hud"),
//         "flashUpdate" (only the given keys, with the rules of "flash").
//   options.builtin: the caller is a built-in source (may use built-in-only keys and, for
//         flashes, the card keys); options.pathChecker(path, "image"|"icon") → canonical path
//         or "" to refuse.
// Returns {ok: true, fields, alert, ignored} or {ok: false, error: "InvalidArgument", message}.
// `alert` is the event flag of the call (not stored). Unknown keys are listed in `ignored`.
export function normalizeActivity(input, options) {
    const opts = options || {};
    const mode = opts.mode || "show";
    const builtin = !!opts.builtin;
    const ignored = [];
    if (!isMap(input)) return { ok: false, error: "InvalidArgument", message: "expected a dictionary" };
    const full = mode === "show" || mode === "flash";
    const flashRules = mode === "flash" || mode === "flashUpdate";
    const fields = full ? defaultActivity() : {};
    if (mode === "flash") {
        fields.kind = "hud";
        fields.duration = null;
    }
    let alert = false;
    try {
        const keys = Object.keys(input);
        for (let i = 0; i < keys.length; i++) {
            const key = keys[i];
            const v = input[key];
            if (READ_ONLY.indexOf(key) >= 0) continue;
            if (flashRules && FLASH_IGNORED.indexOf(key) >= 0 &&
                !(builtin && FLASH_BUILTIN_KEPT.indexOf(key) >= 0)) {
                ignored.push(key);
                continue;
            }
            const known = KNOWN.indexOf(key) >= 0 || (builtin && BUILTIN_ONLY.indexOf(key) >= 0) ||
                          (flashRules && key === "duration");
            if (!known) {
                ignored.push(key);
                continue;
            }
            const value = normField(key, v, flashRules ? "flash" : mode, opts, ignored);
            if (key === "alert") {
                alert = value;
                continue;
            }
            fields[key] = value;
        }
        if (fields.countdown > 0 && fields.countup > 0)
            fail("countdown", "not allowed together with countup");
    } catch (e) {
        if (e instanceof Invalid) return { ok: false, error: "InvalidArgument", message: e.message };
        throw e;
    }
    return { ok: true, fields: fields, alert: alert, ignored: ignored };
}

// Normalises End options: {status, dismissAfter, final, token}.
export function normalizeEndOptions(input, options) {
    const opts = options || {};
    if (input === undefined || input === null) input = {};
    if (!isMap(input)) return { ok: false, error: "InvalidArgument", message: "expected a dictionary" };
    const out = { status: "", dismissAfter: null, final: null, token: "", ignored: [] };
    try {
        const keys = Object.keys(input);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const v = input[k];
            if (k === "status") {
                const s = str(k, v);
                if (END_STATUSES.indexOf(s) < 0) fail(k, "expected success, error, cancelled or \"\"");
                out.status = s;
            } else if (k === "dismissAfter") {
                out.dismissAfter = clamp(duration(k, v), 0, LIMITS.dismissMax);
            } else if (k === "final") {
                if (!isMap(v)) fail(k, "expected a dictionary");
                const r = normalizeActivity(v, { mode: "final", builtin: opts.builtin,
                                                 pathChecker: opts.pathChecker });
                if (!r.ok) return { ok: false, error: r.error, message: "final." + r.message };
                out.final = r.fields;
                for (let j = 0; j < r.ignored.length; j++) out.ignored.push("final." + r.ignored[j]);
            } else if (k === "token") {
                out.token = normField("token", v, "update", opts, out.ignored);
            } else {
                out.ignored.push(k);
            }
        }
    } catch (e) {
        if (e instanceof Invalid) return { ok: false, error: "InvalidArgument", message: e.message };
        throw e;
    }
    out.ok = true;
    return out;
}

// Applies normalised fields to a copy of a record. Returns the copy.
export function applyFields(record, fields) {
    const out = Object.assign({}, record);
    const keys = Object.keys(fields);
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k === "token") continue;           // the token is set at creation only
        out[k] = fields[k];
    }
    return out;
}

// Cross-field rules after a merge: countdown xor countup; timeout ≤ ttl.
export function checkMerged(record) {
    if (record.countdown > 0 && record.countup > 0)
        return { ok: false, error: "InvalidArgument", message: "countdown: not allowed together with countup" };
    return { ok: true };
}

// Constant-time comparison of two token strings: the time depends only on the lengths.
export function tokensEqual(a, b) {
    if (typeof a !== "string" || typeof b !== "string" || a.length === 0) return false;
    let diff = a.length ^ b.length;
    const n = Math.max(a.length, b.length);
    for (let i = 0; i < n; i++) {
        const x = i < a.length ? a.charCodeAt(i) : 0;
        const y = i < b.length ? b.charCodeAt(i) : 0;
        diff |= x ^ y;
    }
    return diff === 0;
}

// The kind rank for a (possibly user-reordered) kind order. Higher is more important.
export function kindRankTable(order) {
    const list = Array.isArray(order) && order.length ? order : DEFAULT_KIND_ORDER;
    const table = {};
    for (let i = 0; i < list.length; i++) {
        const rank = list.length - 1 - i;
        const entry = list[i];
        const kinds = Array.isArray(entry) ? entry : [entry];
        for (let j = 0; j < kinds.length; j++)
            if (typeof kinds[j] === "string" && table[kinds[j]] === undefined) table[kinds[j]] = rank;
    }
    // Kinds missing from a user order rank below every listed kind, in default order.
    for (let i = 0; i < KINDS.length; i++)
        if (table[KINDS[i]] === undefined) table[KINDS[i]] = -1;
    return table;
}

// The dictionary returned by List: the normalised keys plus id, state, created, updated.
// Never the token, never internal bookkeeping.
export function publicRecord(record) {
    const out = {};
    const d = defaultActivity();
    const keys = Object.keys(d);
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k === "token" || BUILTIN_ONLY.indexOf(k) >= 0) continue;
        let v = record[k];
        if (v === null) continue;              // derived slots are not reported
        out[k] = v;
    }
    out.id = record.id;
    out.state = record.state;
    out.created = record.created;
    out.updated = record.updated;
    if (record.transient) {
        out.duration = record.duration;
        delete out.timeout;
        delete out.staleAfter;
        delete out.dismissAfterEnd;
        delete out.ttl;
        delete out.bound;
        delete out.sticky;
    }
    return out;
}
