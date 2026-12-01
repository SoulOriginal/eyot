// SPDX-License-Identifier: GPL-3.0-or-later
//
// What an activity shows in each presentation: compact parts, the
// minimal slot of a circle, the expanded card, plus time formatting and the content keys that
// decide between an in-place update and a dissolve.
//
// Explicit slots from the activity win; absent slots are derived here exactly as the API documents,
// so the view also works with activities that were not run through the presenter.
//
// Pure module: no Qt imports, time is passed in.

export const GLYPHS = ["check", "cross", "dot", "dash", "play", "pause", "moon", "mic", "camera",
                       "screen", "bell", "bolt", "warning", "timer", "battery", "spinner"];

const SLOT_TYPES = ["text", "icon", "image", "progress", "ring", "countdown", "countup", "glyph",
                    "spinner", "none"];

const KIND_GLYPH = {
    generic: "dot", media: "play", timer: "timer", progress: "bolt", call: "bell",
    recording: "screen", privacy: "mic", navigation: "dot", notification: "bell",
    status: "dot", hud: "dot"
};

/** Glyph used when an activity has neither image nor icon. */
export function kindGlyph(kind) {
    return KIND_GLYPH[kind] || "dot";
}

function str(v) {
    return typeof v === "string" ? v : "";
}

/**
 * A list as a plain array. Lists that crossed the QML/C++ boundary (QVariantList) arrive as
 * array-like sequence objects for which Array.isArray() is false.
 */
export function toArray(v) {
    if (Array.isArray(v))
        return v;
    if (v !== null && typeof v === "object" && typeof v.length === "number")
        return Array.prototype.slice.call(v);
    return null;
}

function hasNumber(v) {
    return typeof v === "number" && Number.isFinite(v);
}

/** A slot {type, value, color} in canonical form, or null when it is absent or invalid. */
export function normaliseSlot(slot) {
    if (!slot || typeof slot !== "object")
        return null;
    const type = SLOT_TYPES.indexOf(slot.type) >= 0 ? slot.type : null;
    if (!type)
        return null;
    let value = slot.value;
    if (type === "progress" || type === "ring")
        value = Math.max(0, Math.min(1, Number(value) || 0));
    else if (type === "countdown" || type === "countup")
        value = Number(value) || 0;
    else if (type === "glyph")
        value = GLYPHS.indexOf(value) >= 0 ? value : "dot";
    else if (type !== "none")
        value = str(value);
    return { type: type, value: value, color: str(slot.color) || "auto" };
}

function hasSlot(activity, key) {
    const s = activity && activity[key];
    return !!(s && typeof s === "object" && typeof s.type === "string" && s.type !== "");
}

function accentOf(activity) {
    return activity && typeof activity.accent === "string" && activity.accent !== "" ? activity.accent : "auto";
}

function endStatus(activity) {
    if (!activity || activity.state !== "ended")
        return "";
    const s = activity.endStatus || activity.status || "";
    return ["success", "error", "cancelled"].indexOf(s) >= 0 ? s : "";
}

/** The status glyph of an ended activity during its dismiss window, or null. */
export function statusSlot(activity) {
    switch (endStatus(activity)) {
    case "success": return { type: "glyph", value: "check", color: "positive" };
    case "error": return { type: "glyph", value: "cross", color: "negative" };
    case "cancelled": return { type: "glyph", value: "dash", color: "dim" };
    }
    return null;
}

/** Leading slot: explicit, else image, else icon, else the kind glyph. */
export function leadingSlot(activity) {
    if (hasSlot(activity, "leading"))
        return normaliseSlot(activity.leading);
    if (str(activity.image))
        return { type: "image", value: activity.image, color: "auto" };
    if (str(activity.icon))
        return { type: "icon", value: activity.icon, color: "auto" };
    return { type: "glyph", value: kindGlyph(activity.kind), color: accentOf(activity) };
}

/** Trailing slot: explicit, else countdown/countup, ring, spinner, none. */
export function trailingSlot(activity) {
    const status = statusSlot(activity);
    if (status)
        return status;
    const explicit = hasSlot(activity, "trailing") ? normaliseSlot(activity.trailing) : null;
    // media: the equaliser, drawn by the view, unless the trailing slot carries text
    // or a glyph (a ring or nothing derived from the activity is replaced)
    if (activity.kind === "media" && (!explicit || explicit.type === "ring" || explicit.type === "none"))
        return { type: "equalizer", value: "", color: accentOf(activity) };
    if (explicit)
        return explicit;
    if (hasNumber(activity.countdown) && activity.countdown > 0)
        return { type: "countdown", value: activity.countdown, color: accentOf(activity) };
    if (hasNumber(activity.countup) && activity.countup > 0)
        return { type: "countup", value: activity.countup, color: accentOf(activity) };
    if (hasNumber(activity.progress) && activity.progress >= 0)
        return { type: "ring", value: Math.min(1, activity.progress), color: accentOf(activity) };
    if (activity.indeterminate === true)
        return { type: "spinner", value: "", color: accentOf(activity) };
    return { type: "none", value: "", color: "auto" };
}

/** The slot of a detached circle (`minimal`). */
export function minimalSlot(activity) {
    const status = statusSlot(activity);
    if (status)
        return status;
    if (hasSlot(activity, "minimal"))
        return normaliseSlot(activity.minimal);
    const t = trailingSlot(activity);
    if (t.type === "countdown" || t.type === "ring" || t.type === "countup")
        return t;
    return leadingSlot(activity);
}

/**
 * Compact composition: {leading, title, subtitle, trailing, private}.
 * `opts` = {showTitle, showSubtitle}.
 */
export function compactParts(activity, opts) {
    const o = opts || {};
    const priv = activity.private === true;
    return {
        leading: leadingSlot(activity),
        title: o.showTitle === false ? "" : str(activity.title),
        subtitle: o.showSubtitle === false || priv ? "" : str(activity.subtitle),
        trailing: trailingSlot(activity),
        private: priv
    };
}

function regionSlots(region, max) {
    if (!region)
        return [];
    const list = toArray(region) || [region];
    const out = [];
    for (const s of list) {
        const n = normaliseSlot(s);
        if (n && out.length < max)
            out.push(n);
    }
    return out;
}

function normaliseActions(actions) {
    const list = toArray(actions);
    if (!list)
        return [];
    const out = [];
    for (const a of list) {
        if (!a || typeof a !== "object" || !str(a.id))
            continue;
        out.push({
            id: a.id,
            label: str(a.label),
            icon: str(a.icon),
            style: ["default", "destructive", "toggle"].indexOf(a.style) >= 0 ? a.style : "default",
            toggled: a.toggled === true
        });
        if (out.length === 3)
            break;
    }
    return out;
}

/**
 * Expanded card model: {layout, leading, center, trailing, title, subtitle, body,
 * progress, indeterminate, actions, status}. `center` is a list of text lines for `list`.
 * `opts.hidePrivate` hides subtitle and body of private activities.
 */
export function cardModel(activity, opts) {
    const o = opts || {};
    // the presenter's card carries {layout, regions}; a raw activity carries `expanded`
    const ex = activity.regions && typeof activity.regions === "object"
        ? Object.assign({ layout: activity.layout }, activity.regions)
        : activity.expanded && typeof activity.expanded === "object" ? activity.expanded : {};
    let layout = ["standard", "media", "list"].indexOf(ex.layout) >= 0 ? ex.layout : "standard";
    if (!ex.layout && activity.kind === "media")
        layout = "media";
    const priv = (activity.private === true && o.hidePrivate === true) || activity.cardMasked === true;
    const leadingList = regionSlots(ex.leading, 4);
    const trailingList = regionSlots(ex.trailing, 4);
    // text slots derived from title, subtitle and body carry a role; those are drawn as such
    const centerList = regionSlots(ex.center, layout === "list" ? 6 : 4)
        .filter((sl, i) => !(toArray(ex.center) || [ex.center])[i] || !(toArray(ex.center) || [ex.center])[i].role);
    const bottomList = regionSlots(ex.bottom, 4);

    let leading = leadingList.length ? leadingList[0] : null;
    if (!leading) {
        if (str(activity.image))
            leading = { type: "image", value: activity.image, color: "auto" };
        else if (str(activity.icon))
            leading = { type: "icon", value: activity.icon, color: "auto" };
        else if (layout !== "list")
            leading = { type: "glyph", value: kindGlyph(activity.kind), color: accentOf(activity) };
    }
    let trailing = trailingList.length ? trailingList[0] : null;
    const status = statusSlot(activity);
    if (status)
        trailing = status;
    if (!trailing && layout === "standard") {
        const t = trailingSlot(activity);
        if (t.type === "countdown" || t.type === "countup" || t.type === "ring" || t.type === "spinner")
            trailing = t;
    }
    const progress = hasNumber(activity.progress) && activity.progress >= 0 ? Math.min(1, activity.progress) : -1;
    return {
        layout: layout,
        leading: leading,
        trailing: trailing,
        center: centerList,
        bottom: bottomList,
        title: str(activity.title),
        subtitle: priv ? "" : str(activity.subtitle),
        body: priv || layout !== "standard" ? "" : str(activity.body),
        progress: progress,
        indeterminate: activity.indeterminate === true,
        actions: normaliseActions(activity.actions),
        accent: accentOf(activity),
        status: endStatus(activity),
        countdown: hasNumber(activity.countdown) ? activity.countdown : 0
    };
}

/**
 * Action id of a click on the media progress bar: "seek:<fraction 0..1, 4 digits>".
 */
export function seekAction(x, width) {
    const f = width > 0 ? Math.max(0, Math.min(1, x / width)) : 0;
    return "seek:" + f.toFixed(4);
}

/**
 * HUD composition: {icon, glyph, value (0..1 or -1), text, over (above 100 %)}. `over` is a value
 * above the maximum, or a HUD whose source says so (`over: true`, e.g. a volume above 100 %).
 */
export function hudModel(activity) {
    const p = hasNumber(activity.progress) ? activity.progress : -1;
    const lead = leadingSlot(activity);
    const max = hasNumber(activity.maximum) && activity.maximum > 0 ? activity.maximum : 1;
    return {
        leading: lead,
        value: p >= 0 ? Math.min(1, p / max) : -1,
        raw: p,
        over: p > 1 || activity.over === true,
        text: str(activity.title),
        subtitle: str(activity.subtitle)
    };
}

/** Whether two slots draw the same thing (the shared element needs the same picture). */
export function sameSlot(a, b) {
    return !!a && !!b && a.type === b.type && String(a.value) === String(b.value);
}

function slotKey(s) {
    return s ? s.type : "-";
}

/**
 * Content key of a presentation: equal keys mean "same layout, update in place";
 * different keys dissolve.
 */
export function contentKey(kind, activity, extra) {
    if (!activity)
        return kind + "|" + (extra || "");
    if (kind === "compact") {
        const c = compactParts(activity, {});
        return [kind, activity.id, slotKey(c.leading), c.title !== "", c.subtitle !== "", slotKey(c.trailing), extra || ""].join("|");
    }
    if (kind === "circle")
        return [kind, activity.id, slotKey(minimalSlot(activity))].join("|");
    if (kind === "card") {
        const m = cardModel(activity, {});
        return [kind, activity.id, m.layout, slotKey(m.leading), slotKey(m.trailing), m.actions.length,
                m.body !== "", m.progress >= 0, extra || ""].join("|");
    }
    if (kind === "hud") {
        const h = hudModel(activity);
        // transients of one kind replace each other in place
        return [kind, activity.mergeKey || activity.kind || "", slotKey(h.leading), h.value >= 0].join("|");
    }
    return [kind, activity.id].join("|");
}

function pad2(n) {
    return n < 10 ? "0" + n : String(n);
}

/**
 * Countdown text: "m:ss", "h:mm:ss" from one hour; `short` gives "25m", "1h", or
 * seconds ("45s") below one minute. Never negative.
 */
export function formatCountdown(targetMs, nowMs, short) {
    const left = Math.max(0, Math.ceil((targetMs - nowMs) / 1000));
    return formatSeconds(left, short);
}

/** Elapsed-time text for countup. */
export function formatCountup(startMs, nowMs, short) {
    return formatSeconds(Math.max(0, Math.floor((nowMs - startMs) / 1000)), short);
}

export function formatSeconds(total, short) {
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    if (short) {
        if (h > 0)
            return h + "h";
        if (m > 0)
            return Math.ceil(total / 60) + "m";
        return s + "s";
    }
    if (h > 0)
        return h + ":" + pad2(m) + ":" + pad2(s);
    return m + ":" + pad2(s);
}

/**
 * Delay (ms) until the displayed text of a countdown/countup changes: the next second
 * boundary, or the next minute boundary for the short form above one minute.
 */
export function nextTick(type, value, nowMs, short) {
    if (type === "countdown") {
        const left = value - nowMs;
        if (left <= 0)
            return -1;
        const step = short && left > 60000 ? 60000 : 1000;
        const rem = left % step;
        return rem === 0 ? step : rem;
    }
    if (type === "countup") {
        const el = Math.max(0, nowMs - value);
        const step = short && el >= 60000 ? 60000 : 1000;
        return step - (el % step);
    }
    return -1;
}

/**
 * Built-in glyph for well-known icon names (HUDs, media buttons), so that these look the same
 * in every icon theme; "" when the icon should be loaded from the theme or the file.
 */
export function glyphForIcon(name) {
    const n = str(name);
    if (n === "")
        return "";
    if (GLYPHS.indexOf(n) >= 0 && n !== "spinner")
        return n;
    if (n === "audio-volume-muted" || n === "audio-volume-muted-symbolic")
        return "volume-muted";
    if (n.indexOf("audio-volume-") === 0)
        return "volume";
    if (n === "microphone-sensitivity-muted" || n === "microphone-sensitivity-muted-symbolic")
        return "mic-muted";
    if (n.indexOf("microphone-sensitivity-") === 0 || n.indexOf("audio-input-microphone") === 0)
        return "mic";
    if (n.indexOf("video-display-brightness") === 0 || n.indexOf("input-keyboard-brightness") === 0
            || n.indexOf("display-brightness") === 0)
        return "brightness";
    if (n.indexOf("keyboard-layout") === 0 || n.indexOf("input-keyboard") === 0)
        return "keyboard";
    if (n.indexOf("battery-profile-") === 0 || n === "speedometer")
        return "bolt";
    if (n.indexOf("media-playback-start") === 0)
        return "play";
    if (n.indexOf("media-playback-pause") === 0)
        return "pause";
    if (n.indexOf("media-skip-backward") === 0)
        return "previous";
    if (n.indexOf("media-skip-forward") === 0)
        return "next";
    if (n.indexOf("notifications-disabled") === 0 || n.indexOf("notification-disabled") === 0)
        return "moon";
    if (n.indexOf("dialog-warning") === 0)
        return "warning";
    if (n.indexOf("chronometer") === 0 || n.indexOf("alarm") === 0)
        return "timer";
    return networkGlyph(n);
}

// Network icons (the network source, NetworkManager's names in the icon theme): Wi-Fi with the
// signal level, wired, VPN, airplane mode, no internet.
function networkGlyph(n) {
    if (n.indexOf("network-wireless-signal-") === 0) {
        const level = n.substring("network-wireless-signal-".length).replace("-symbolic", "");
        return level === "ok" ? "wifi-2" : level === "weak" ? "wifi-1" : level === "none" ? "wifi-0" : "wifi";
    }
    if (n.indexOf("network-wireless-disconnected") === 0 || n.indexOf("network-wireless-off") === 0)
        return "wifi-off";
    if (n.indexOf("network-wireless") === 0)
        return "wifi";
    if (n.indexOf("network-wired-disconnected") === 0 || n.indexOf("network-wired-unavailable") === 0)
        return "ethernet-off";
    if (n.indexOf("network-wired") === 0)
        return "ethernet";
    if (n.indexOf("network-vpn") === 0)
        return "lock";
    if (n.indexOf("network-flightmode") === 0 || n.indexOf("airplane-mode") === 0)
        return "airplane";
    if (n.indexOf("network-limited") === 0 || n.indexOf("network-offline") === 0)
        return "globe-off";
    return "";
}
