// SPDX-License-Identifier: GPL-3.0-or-later
//
// Notification mirror: turns a notification forwarded by Plasma's
// notification watcher into an expandable transient. Pure module.
//
// notification = {id, app, replacesId, icon, summary, body, actions: [key, label, ...],
//                 hints: {urgency, "desktop-entry", "image-path", ...}, timeout}
// settings = sources.notifications {duration, showBody, denyList}

export const MAX_ACTIONS = 3;

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " };

// Notification bodies may carry a small subset of HTML (b, i, u, a, img, br). The island shows
// plain text only: line breaks stay, tags go, entities are decoded.
export function stripMarkup(text) {
    let s = String(text || "");
    s = s.replace(/<br\s*\/?>/gi, "\n").replace(/<\/p\s*>/gi, "\n");
    s = s.replace(/<img\b[^>]*>/gi, "");
    s = s.replace(/<[^>]*>/g, "");
    s = s.replace(/&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});/g, function (m, e) {
        if (e[0] === "#") {
            const code = e[1] === "x" || e[1] === "X" ? parseInt(e.substring(2), 16) : parseInt(e.substring(1), 10);
            if (!isFinite(code) || code <= 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return "";
            return String.fromCodePoint(code);
        }
        const v = ENTITIES[e.toLowerCase()];
        return v !== undefined ? v : m;
    });
    s = s.replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n");
    return s.trim();
}

// Icon: a theme name, an absolute path or a file:// URL (the model checks paths); "" otherwise.
export function iconOf(icon, hints) {
    const candidates = [icon, hints && hints["image-path"], hints && hints.image_path];
    for (let i = 0; i < candidates.length; i++) {
        let c = typeof candidates[i] === "string" ? candidates[i].trim() : "";
        if (c === "") continue;
        if (c.indexOf("file://") === 0) {
            try {
                c = decodeURIComponent(c.substring(7));
            } catch (e) {
                continue;
            }
        }
        if (c[0] === "/" || /^[A-Za-z0-9._-]{1,128}$/.test(c)) return c;
    }
    return "";
}

// Actions arrive as [key, label, key, label, ...]; "default" is the body click.
// → {actions: [{id, label}], defaultAction}
export function actionsOf(list) {
    const out = [];
    let defaultAction = "";
    const a = Array.isArray(list) ? list : [];
    for (let i = 0; i + 1 < a.length; i += 2) {
        const key = String(a[i]);
        const label = String(a[i + 1] || "").trim();
        if (key === "") continue;
        if (key === "default") {
            defaultAction = key;
            continue;
        }
        // Action ids of the model: [A-Za-z0-9._:-], ≤ 64.
        if (!/^[A-Za-z0-9._:-]{1,64}$/.test(key) || label === "") continue;
        if (out.length < MAX_ACTIONS) out.push({ id: key, label: label.length > 32 ? label.substring(0, 31) + "…" : label });
    }
    return { actions: out, defaultAction: defaultAction };
}

function lower(s) {
    return String(s || "").trim().toLowerCase();
}

// The application is on the deny list (matched against the name and the desktop entry).
export function denied(n, denyList) {
    const list = Array.isArray(denyList) ? denyList.map(lower).filter(function (x) { return x !== ""; }) : [];
    if (list.length === 0) return false;
    const hints = n.hints || {};
    const names = [lower(n.app), lower(hints["desktop-entry"]), lower(hints["x-kde-appname"])];
    return names.some(function (x) { return x !== "" && list.indexOf(x) >= 0; });
}

// urgency hint: 0 low, 1 normal, 2 critical.
export function urgencyOf(hints) {
    const u = Number(hints && hints.urgency);
    return isFinite(u) ? u : 1;
}

// The flash for a notification, or null if it is not mirrored.
export function toFlash(n, settings, inhibited) {
    const s = settings || {};
    if (!n || inhibited) return null;
    if (denied(n, s.denyList)) return null;
    const hints = n.hints || {};
    // Plasma's own transient chatter (volume, brightness ...) and resident notifications.
    if (hints.transient === true && hints["x-kde-origin-name"] === undefined && lower(n.app) === "") return null;
    const summary = stripMarkup(n.summary).replace(/\s+/g, " ");
    const body = s.showBody === false ? "" : stripMarkup(n.body);
    const app = String(n.app || "").trim();
    if (summary === "" && body === "") return null;
    const acts = actionsOf(n.actions);
    const props = {
        kind: "notification",
        private: true,
        expandable: true,
        title: summary !== "" ? summary : app,
        subtitle: app,
        body: body,
        duration: Math.max(1, Math.min(60, Number(s.duration) || 5)),
        mergeKey: "n" + (Number(n.replacesId) > 0 ? Number(n.replacesId) : Number(n.id)),
        actions: acts.actions
    };
    // No icon: the kind's own glyph is shown.
    const icon = iconOf(n.icon, hints);
    if (icon !== "") props.icon = icon;
    if (acts.defaultAction !== "") props.defaultAction = acts.defaultAction;
    if (urgencyOf(hints) >= 2) props.priority = "high";
    return props;
}
