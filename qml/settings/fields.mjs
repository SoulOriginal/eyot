// SPDX-License-Identifier: GPL-3.0-or-later
//
// What the settings window edits: the kind and range of every
// settings.json key and every design token, and the page that shows it. The ranges of settings
// mirror schema.mjs (a test checks both ends against it); the kinds of tokens come from the
// token table of tokens.mjs, so new tokens and enum values appear without changes here.
// Labels live in the QML pages (translatable there).
//
// Pure module: no Qt imports.

import * as Schema from "../logic/schema.mjs";
import * as Tokens from "../logic/tokens.mjs";
import * as Activity from "../logic/activity.mjs";

// The pages of the window, in sidebar order.
export const PAGES = ["appearance", "content", "sources", "animation", "behaviour", "presets", "about"];

// ---------------------------------------------------------------------------------------------
// settings.json. kind: bool | int | real | enum | list | numbers | strings |
// kindOrder | priority | thickness ("auto" or whole pixels). int/real/thickness: min, max, step,
// unit ("ms", "s", "%", "px").

const OSD_HUDS = ["volume", "mute", "microphone", "brightness", "keyboardBrightness", "layout", "powerProfile"];
const SHOW_OVER = ["critical", "call", "timerFinished", "hud"].concat(
    Activity.KINDS.filter(function (k) { return k !== "hud" && k !== "call"; }));

export const SETTINGS = {
    "preset": { kind: "preset", page: "appearance" },
    "appearance.animationStyle": { kind: "enum", values: ["off", "simple", "smooth", "expressive"], page: "animation" },
    "presentation.mode": { kind: "enum", values: ["full", "pill"], page: "behaviour" },
    "placement.mode": { kind: "enum", values: ["screen-top", "in-top-panel"], page: "behaviour" },
    "placement.panelThickness": { kind: "thickness", min: 16, max: 160, step: 1, unit: "px", page: "behaviour" },
    "placement.panelInset": { kind: "int", min: 0, max: 16, step: 1, unit: "px", page: "behaviour" },
    "placement.followAnchor": { kind: "bool", page: "behaviour" },
    "screens.mode": { kind: "enum", values: ["primary", "all", "active"], page: "behaviour" },
    "mouse.hoverExpands": { kind: "bool", page: "behaviour" },
    "mouse.hoverDelay": { kind: "int", min: 0, max: 5000, step: 50, unit: "ms", page: "behaviour" },
    "mouse.leaveGrace": { kind: "int", min: 0, max: 5000, step: 20, unit: "ms", page: "behaviour" },
    "mouse.clickOpensCard": { kind: "bool", page: "behaviour" },
    "mouse.wheel": { kind: "enum", values: ["kind", "cycle", "none"], page: "behaviour" },
    "queue.maxCircles": { kind: "int", min: 1, max: 2, step: 1, page: "sources" },
    "queue.keepMediaVisible": { kind: "bool", page: "sources" },
    "timeouts.hud": { kind: "real", min: 0.5, max: 10, step: 0.1, unit: "s", page: "sources" },
    "timeouts.flash": { kind: "real", min: 0.5, max: 10, step: 0.1, unit: "s", page: "sources" },
    "timeouts.alert": { kind: "real", min: 1, max: 30, step: 0.5, unit: "s", page: "sources" },
    "timeouts.transientWait": { kind: "real", min: 1, max: 60, step: 1, unit: "s", page: "sources" },
    "motion.enabled": { kind: "bool", page: "animation" },
    "motion.reduce": { kind: "bool", page: "animation" },
    "motion.overshoot": { kind: "bool", page: "animation" },
    "motion.followPlasmaSpeed": { kind: "bool", page: "animation" },
    "fullscreen.showOver": { kind: "list", values: SHOW_OVER, page: "behaviour" },
    "privacy.dots": { kind: "bool", page: "behaviour" },
    "privacy.hidePrivateWhileSharing": { kind: "bool", page: "behaviour" },
    "priorities.kindOrder": { kind: "kindOrder", page: "sources" },
    "api.enabled": { kind: "bool", page: "sources" },
    "startup.autostart": { kind: "bool", page: "behaviour" },
    "startup.dbusActivation": { kind: "bool", page: "behaviour" },

    "sources.media.enabled": { kind: "bool", page: "sources" },
    "sources.media.hideWhenPausedAfter": { kind: "real", min: 0, max: 3600, step: 10, unit: "s", page: "sources" },
    "sources.media.wheelStep": { kind: "int", min: 1, max: 25, step: 1, unit: "%", page: "sources" },
    "sources.media.fetchRemoteArt": { kind: "bool", page: "sources" },
    "sources.media.equaliserTimeout": { kind: "real", min: 0, max: 3600, step: 5, unit: "s", page: "sources" },
    "sources.media.spectrum": { kind: "bool", page: "sources" },
    "sources.media.trustedArtHosts": { kind: "strings", maxCount: 16, page: "sources" },
    "sources.clock.enabled": { kind: "bool", page: "sources" },
    "sources.osd.enabled": { kind: "bool", page: "sources" },
    "sources.osd.mode": { kind: "enum", values: ["mirror", "replace"], page: "sources" },
    "sources.osd.huds": { kind: "list", values: OSD_HUDS, page: "sources" },
    "sources.osd.keysOnly": { kind: "bool", page: "sources" },
    "sources.dnd.enabled": { kind: "bool", page: "sources" },
    "sources.dnd.flash": { kind: "bool", page: "sources" },
    "sources.battery.enabled": { kind: "bool", page: "sources" },
    "sources.battery.thresholds": { kind: "numbers", min: 1, max: 99, maxCount: 3, page: "sources" },
    "sources.battery.chargeEvents": { kind: "bool", page: "sources" },
    "sources.jobs.enabled": { kind: "bool", page: "sources" },
    "sources.jobs.expiry": { kind: "real", min: 1, max: 600, step: 1, unit: "s", page: "sources" },
    "sources.privacy.enabled": { kind: "bool", page: "sources" },
    "sources.privacy.microphone": { kind: "bool", page: "sources" },
    "sources.privacy.camera": { kind: "bool", page: "sources" },
    "sources.privacy.screen": { kind: "bool", page: "sources" },
    "sources.notifications.enabled": { kind: "bool", page: "sources" },
    "sources.notifications.duration": { kind: "real", min: 1, max: 60, step: 0.5, unit: "s", page: "sources" },
    "sources.notifications.showBody": { kind: "bool", page: "sources" },
    "sources.notifications.denyList": { kind: "strings", maxCount: 64, page: "sources" },
    "sources.timer.enabled": { kind: "bool", page: "sources" },
    "sources.timer.quick": { kind: "numbers", min: 1, max: 600, maxCount: 6, page: "sources" },
    "sources.timer.sound": { kind: "bool", page: "sources" },
    "sources.network.enabled": { kind: "bool", page: "sources" },
    "sources.network.wifi": { kind: "bool", page: "sources" },
    "sources.network.wired": { kind: "bool", page: "sources" },
    "sources.network.vpn": { kind: "bool", page: "sources" },
    "sources.network.airplane": { kind: "bool", page: "sources" },
    "sources.network.noInternet": { kind: "enum", values: ["activity", "flash", "off"], page: "sources" },
    "sources.network.showNames": { kind: "bool", page: "sources" },
    "sources.bluetooth.enabled": { kind: "bool", page: "sources" },
    "sources.bluetooth.connections": { kind: "bool", page: "sources" },
    "sources.bluetooth.lowBattery": { kind: "int", min: 0, max: 50, step: 5, unit: "%", page: "sources" },
    "sources.audioOutput.enabled": { kind: "bool", page: "sources" },
    "sources.audioOutput.ports": { kind: "bool", page: "sources" },
    "sources.display.enabled": { kind: "bool", page: "sources" },
    "sources.display.builtIn": { kind: "bool", page: "sources" },
    "sources.drives.enabled": { kind: "bool", page: "sources" },
    "sources.kdeconnect.enabled": { kind: "bool", page: "sources" },
    "sources.kdeconnect.calls": { kind: "bool", page: "sources" },
    "sources.kdeconnect.muteButton": { kind: "bool", page: "sources" },
    "sources.kdeconnect.missedCallFor": { kind: "real", min: 0, max: 3600, step: 30, unit: "s", page: "sources" },
    "sources.kdeconnect.battery": { kind: "bool", page: "sources" },
    "sources.kdeconnect.lowBattery": { kind: "int", min: 5, max: 50, step: 1, unit: "%", page: "sources" },
    "sources.kdeconnect.files": { kind: "bool", page: "sources" },
    "sources.kdeconnect.findPhone": { kind: "bool", page: "sources" },
    "sources.nightlight.enabled": { kind: "bool", page: "sources" },
    "sources.nightlight.transitions": { kind: "bool", page: "sources" },
    "sources.health.enabled": { kind: "bool", page: "sources" },
    "sources.health.disk": { kind: "bool", page: "sources" },
    "sources.health.diskPercent": { kind: "real", min: 1, max: 50, step: 1, unit: "%", page: "sources" },
    "sources.health.diskGiB": { kind: "real", min: 0.5, max: 1000, step: 0.5, unit: "GiB", page: "sources" },
    "sources.health.temperature": { kind: "bool", page: "sources" },
    "sources.health.tempLimit": { kind: "int", min: 40, max: 120, step: 1, unit: "°C", page: "sources" },
    "sources.vault.enabled": { kind: "bool", page: "sources" },
    "sources.vault.flash": { kind: "bool", page: "sources" }
};

// Built-in sources in display order: settings key, whether the user may change its
// priority (priorities.<id>) and its default priority as the source asks for it.
// `timeout`: what the optional sources.<id>.timeout means for the source, so the window offers
// the right control (EyotSource.withOverrides applies it):
//   "activity"  the source shows activities: they hide after it (its pop-ups, if any, stay at
//               most 10 s of it);
//   "flash"     the source only shows pop-ups: it is how long they stay (0.5–10 s);
//   "none"      no override (the source has its own duration setting, or shows nothing).
export const SOURCES = [
    { id: "media", priority: "normal", timeout: "activity" },
    { id: "clock", priority: "", timeout: "none" },
    { id: "osd", priority: "", timeout: "flash" },
    { id: "dnd", priority: "", timeout: "flash" },
    { id: "battery", priority: "", timeout: "activity" },
    { id: "jobs", priority: "normal", timeout: "activity" },
    { id: "privacy", priority: "low", timeout: "activity" },
    { id: "notifications", priority: "", timeout: "none" },
    { id: "timer", priority: "normal", timeout: "activity" },
    { id: "network", priority: "", timeout: "activity" },
    { id: "bluetooth", priority: "", timeout: "flash" },
    { id: "audioOutput", priority: "", timeout: "flash" },
    { id: "display", priority: "", timeout: "flash" },
    { id: "drives", priority: "normal", timeout: "activity" },
    { id: "kdeconnect", priority: "", timeout: "activity" },
    { id: "nightlight", priority: "", timeout: "flash" },
    { id: "health", priority: "", timeout: "activity" },
    { id: "vault", priority: "high", timeout: "activity" }
];

export function sourceTimeoutKind(id) {
    const s = SOURCES.find(function (e) { return e.id === id; });
    return s ? s.timeout : "none";
}

// The range of sources.<id>.timeout when it is a pop-up duration ("flash" sources).
export const SOURCE_FLASH_DURATION = { min: 0.5, max: 10, step: 0.5, initial: 2.5 };

// Optional per-source timeout override (sources.<id>.timeout, seconds; absent = the source's
// own) — read by every built-in source (EyotSource.withOverrides).
export const SOURCE_TIMEOUT = { kind: "real", min: 0, max: 3600, step: 1, unit: "s" };

// ---------------------------------------------------------------------------------------------
// Tokens: the page of each token group; kinds come from tokens.mjs.

const TOKEN_PAGES = [
    // content of the idle island and of the parts
    ["idle.mode", "content"], ["idle.card", "content"],
    ["compact.center", "content"], ["compact.centerGap", "content"],
    ["compact.showTitle", "content"], ["compact.showSubtitle", "content"],
    ["threePart.", "content"],
    ["motion.", "animation"],
    // everything else: appearance
    ["", "appearance"]
];

export function tokenPage(path) {
    for (let i = 0; i < TOKEN_PAGES.length; i++) {
        const p = TOKEN_PAGES[i][0];
        if (p === "" || path === p || (p.charAt(p.length - 1) === "." && path.indexOf(p) === 0))
            return TOKEN_PAGES[i][1];
    }
    return "appearance";
}

// Descriptor of a token from its type in tokens.mjs:
//   {kind: int|real|bool|radius|color|colorOrNone|enum|string|font|list|gradient|springs|profile,
//    min, max, values}
export function tokenField(path) {
    const type = Tokens.tokenType(path);
    if (type === "")
        return null;
    const parts = type.split(":");
    const out = { path: path, page: tokenPage(path) };
    switch (parts[0]) {
    case "int":
        out.kind = "int";
        out.min = Number(parts[1]);
        out.max = Number(parts[2]);
        out.unit = /Weight$/.test(path) || path === "media.eqBars" ? "" : "px";
        break;
    case "real":
        out.kind = "real";
        out.min = Number(parts[1]);
        out.max = Number(parts[2]);
        break;
    case "enum":
        out.kind = "enum";
        out.values = parts[1].split("|");
        break;
    case "list":
        out.kind = "list";
        out.values = parts[1].split("|");
        break;
    case "color?":
        out.kind = "colorOrNone";
        break;
    default:
        out.kind = parts[0];
    }
    return out;
}

// ---------------------------------------------------------------------------------------------
// Lookups and coverage

export function settingField(path) {
    if (Object.prototype.hasOwnProperty.call(SETTINGS, path))
        return Object.assign({ path: path, scope: "settings" }, SETTINGS[path]);
    const m = /^priorities\.([a-z][A-Za-z0-9]{0,31})$/.exec(path);
    if (m)
        return { path: path, scope: "settings", kind: "priority", values: [""].concat(Activity.PRIORITIES), page: "sources" };
    if (/^sources\.[a-z][A-Za-z0-9]{0,31}\.timeout$/.test(path))
        return Object.assign({ path: path, scope: "settings", optional: true, page: "sources" }, SOURCE_TIMEOUT);
    return null;
}

// Every settings path the schema knows (leaves of defaultSettings, without the internal
// priorities.sources map).
export function settingsPaths() {
    const out = [];
    const walk = function (obj, prefix) {
        const keys = Object.keys(obj);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const path = prefix ? prefix + "." + k : k;
            if (path === "schemaVersion" || path === "tokenOverrides" || path === "priorities.sources")
                continue;
            const v = obj[k];
            if (v !== null && typeof v === "object" && !Array.isArray(v))
                walk(v, path);
            else
                out.push(path);
        }
    };
    walk(Schema.defaultSettings(), "");
    return out;
}

// Paths shown on `page`: settings (scope "settings") and tokens (scope "token").
export function pagePaths(page) {
    const out = { settings: [], tokens: [] };
    const s = settingsPaths();
    for (let i = 0; i < s.length; i++) {
        const f = settingField(s[i]);
        if (f && f.page === page)
            out.settings.push(s[i]);
    }
    const t = Tokens.tokenNames();
    for (let i = 0; i < t.length; i++)
        if (tokenPage(t[i]) === page)
            out.tokens.push(t[i]);
    return out;
}
