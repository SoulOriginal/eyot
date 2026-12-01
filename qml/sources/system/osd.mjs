// SPDX-License-Identifier: GPL-3.0-or-later
//
// OSD HUDs: the rules of both modes as pure functions. No Qt imports,
// no clock: time is an argument.
//
// Mirror mode turns Plasma's own OSD signals into HUDs. The icon name is the discriminator;
// the text of osdText is localised by Plasma and is shown as it is, never parsed.
// Replace mode builds the same HUDs from first-party events (audio server, screen brightness,
// keyboard layouts, power profile, keyboard brightness) and decides which of them the user
// caused.

export const HUD_TYPES = ["volume", "mute", "microphone", "brightness", "keyboardBrightness",
                          "layout", "powerProfile"];

// HUDs of one group replace each other in place: mute and volume share a pill.
const GROUP = {
    volume: "audio",
    mute: "audio",
    microphone: "microphone",
    brightness: "brightness",
    keyboardBrightness: "keyboardBrightness",
    layout: "layout",
    powerProfile: "powerProfile"
};

export const MERGE_PREFIX = "eyot.osd.";

// Contexts of org.kde.ScreenBrightness.BrightnessChanged that stand for a user action. The
// brightness keys and shortcuts arrive as "brightness_key" from "(internal)"; profile changes
// ("profile_brightness") and other automatic changes are not user actions.
export const BRIGHTNESS_USER_CONTEXTS = ["brightness_key"];

// Global shortcuts (kglobalaccel component → shortcut → HUD channel) whose changes Plasma
// reports with an OSD. In replace mode a change is taken as the user's when its shortcut was
// pressed just before it: the audio server, the keyboard backlight and the power profile do
// not say why they changed.
export const SHORTCUTS = {
    kmix: {
        increase_volume: "sink", decrease_volume: "sink", increase_volume_small: "sink",
        decrease_volume_small: "sink", mute: "sink",
        increase_microphone_volume: "source", decrease_microphone_volume: "source", mic_mute: "source"
    },
    org_kde_powerdevil: {
        "Increase Keyboard Brightness": "keyboardBrightness",
        "Decrease Keyboard Brightness": "keyboardBrightness",
        "Toggle Keyboard Backlight": "keyboardBrightness",
        powerProfile: "powerProfile"
    }
};
export const CHANNELS = ["sink", "source", "keyboardBrightness", "powerProfile"];

// A key press and the volume change it causes arrive within this window (ms).
export const KEY_WINDOW = 1000;
// Changes this soon after start-up or a default-device switch are not shown (ms).
export const SETTLE_WINDOW = 1000;

function str(v) {
    return typeof v === "string" ? v : (v === undefined || v === null ? "" : String(v));
}

function int(v) {
    const n = Number(v);
    return isFinite(n) ? Math.round(n) : 0;
}

// The HUD type of a mirrored signal, from its icon name; "" for icons that are not mirrored
// (touchpad, wifi, virtual desktops and the like).
export function classify(icon) {
    const n = str(icon);
    if (n.indexOf("audio-volume-muted") === 0) return "mute";
    if (n.indexOf("audio-volume-") === 0) return "volume";
    if (n.indexOf("microphone-sensitivity-") === 0) return "microphone";
    if (n.indexOf("video-display-brightness") === 0) return "brightness";
    if (n.indexOf("input-keyboard-brightness") === 0) return "keyboardBrightness";
    if (n.indexOf("keyboard-layout") === 0) return "layout";
    if (n.indexOf("battery-profile-") === 0 || n === "speedometer") return "powerProfile";
    return "";
}

export function enabledTypes(settings) {
    const osd = settings && settings.sources && settings.sources.osd ? settings.sources.osd : {};
    return list(osd.huds, HUD_TYPES);
}

// Arrays from settings may arrive as sequence objects rather than JavaScript arrays.
function list(v, fallback) {
    if (v === null || v === undefined || typeof v === "string" || typeof v.length !== "number")
        return fallback;
    return Array.prototype.slice.call(v);
}

function typeOn(type, settings) {
    return type !== "" && enabledTypes(settings).indexOf(type) >= 0;
}

// Flash dictionary of a bar HUD: icon, the value as a fraction of `maximumPercent`, and the
// number as the title (the HUD shows the title as its value text, so a volume above 100 %
// still reads right).
export function barHud(type, icon, percent, maximumPercent, text) {
    const p = Math.max(0, int(percent));
    const max = Math.max(100, int(maximumPercent));
    const hud = {
        kind: "hud",
        mergeKey: MERGE_PREFIX + GROUP[type],
        icon: str(icon),
        // Fraction of 100 %; over 100 % the HUD scale goes to `maximum` (drawn as a warning).
        progress: Math.min(p, max) / 100,
        title: String(p)
    };
    if (max > 100)
        hud.maximum = max / 100;
    if (str(text) !== "")
        hud.subtitle = str(text);
    return hud;
}

// Flash dictionary of a text HUD (mute, layout, power profile, several displays).
export function textHud(type, icon, text) {
    return {
        kind: "hud",
        mergeKey: MERGE_PREFIX + GROUP[type],
        icon: str(icon),
        title: str(text)
    };
}

// Mirror mode: osdProgress(s icon, i percent, i maximumPercent, s additionalText).
// Returns the flash dictionary or null when the HUD type is not shown.
export function fromOsdProgress(icon, percent, maximumPercent, text, settings) {
    const type = classify(icon);
    if (!typeOn(type, settings))
        return null;
    return barHud(type, icon, percent, maximumPercent, text);
}

// Whether a text OSD with an audio-volume icon reports muting. The audio shortcuts send
// "audio-volume-muted" (or its "-rtl" variant); a switch of the default output device sends
// the symbolic volume icon of the new device ("audio-volume-high-symbolic", also
// "audio-volume-muted-symbolic" for a muted device) with its name, which the audio output
// source shows on its own and is therefore not mirrored.
export function isMuteText(icon) {
    const n = str(icon);
    return n === "audio-volume-muted" || n === "audio-volume-muted-rtl";
}

// Mirror mode: osdText(s icon, s text).
export function fromOsdText(icon, text, settings) {
    let type = classify(icon);
    if (type === "volume" || type === "mute") {
        if (!isMuteText(icon))
            return null;         // an output device switch, not a mute
        type = "mute";
    }
    if (!typeOn(type, settings))
        return null;
    return textHud(type, icon, text);
}

// ---- replace mode -------------------------------------------------------------------------

export function volumeIcon(percent, muted) {
    if (muted || percent <= 0) return "audio-volume-muted";
    if (percent <= 25) return "audio-volume-low";
    if (percent <= 75) return "audio-volume-medium";
    if (percent <= 100) return "audio-volume-high";
    if (percent <= 125) return "audio-volume-high-warning";
    return "audio-volume-high-danger";
}

export function microphoneIcon(percent, muted) {
    if (muted || percent <= 0) return "microphone-sensitivity-muted";
    if (percent <= 25) return "microphone-sensitivity-low";
    if (percent <= 75) return "microphone-sensitivity-medium";
    return "microphone-sensitivity-high";
}

export function brightnessIsUser(context) {
    return BRIGHTNESS_USER_CONTEXTS.indexOf(str(context)) >= 0;
}

// Percent of a raw value in [0, max].
export function percentOf(value, max) {
    const m = Number(max);
    if (!(m > 0)) return 0;
    return Math.max(0, Math.round(Number(value) * 100 / m));
}

// Correlation state for replace mode: the time of the last shortcut per channel, and a
// settle window after start-up and default-device switches in which nothing is shown.
export function keyState(now) {
    const at = {};
    for (let i = 0; i < CHANNELS.length; i++) at[CHANNELS[i]] = -Infinity;
    return { settleUntil: now + SETTLE_WINDOW, at: at };
}

export function onShortcut(state, component, shortcut, now) {
    const map = SHORTCUTS[str(component)];
    const channel = map && Object.prototype.hasOwnProperty.call(map, str(shortcut)) ? map[str(shortcut)] : "";
    if (channel === "")
        return state;
    const at = Object.assign({}, state.at);
    at[channel] = now;
    return Object.assign({}, state, { at: at });
}

export function onDeviceSwitch(state, now) {
    return Object.assign({}, state, { settleUntil: now + SETTLE_WINDOW });
}

// Whether a change on `channel` is shown: never inside the settle window; with `keysOnly`
// only within KEY_WINDOW after the channel's shortcut.
export function changeShown(state, channel, now, keysOnly) {
    if (now < state.settleUntil)
        return false;
    if (!keysOnly)
        return true;
    const t = state.at[channel];
    return typeof t === "number" && now - t >= 0 && now - t <= KEY_WINDOW;
}

// HUD of a default sink change: {percent, muted, mutedText}. Mute and unmute are reported as
// they are in Plasma: muted → text HUD, otherwise the volume bar.
export function sinkHud(percent, muted, mutedText, settings) {
    if (muted)
        return typeOn("mute", settings) ? textHud("mute", "audio-volume-muted", mutedText) : null;
    if (!typeOn("volume", settings))
        return null;
    const p = Math.max(0, int(percent));
    return barHud("volume", volumeIcon(p, false), p, p > 100 ? 150 : 100, "");
}

export function sourceHud(percent, muted, mutedText, settings) {
    if (!typeOn("microphone", settings))
        return null;
    if (muted)
        return textHud("microphone", "microphone-sensitivity-muted", mutedText);
    const p = Math.max(0, int(percent));
    return barHud("microphone", microphoneIcon(p, false), p, 100, "");
}

export function brightnessHud(value, max, context, settings) {
    if (!brightnessIsUser(context) || !typeOn("brightness", settings))
        return null;
    return barHud("brightness", "video-display-brightness", percentOf(value, max), 100, "");
}

export function keyboardBrightnessHud(value, max, settings) {
    if (!typeOn("keyboardBrightness", settings))
        return null;
    return barHud("keyboardBrightness", "input-keyboard-brightness", percentOf(value, max), 100, "");
}

// layouts: getLayoutsList() as [[shortName, variant, longName], ...].
export function layoutName(layouts, index) {
    const i = int(index);
    const all = list(layouts, []);
    if (i < 0 || i >= all.length) return { short: "", long: "" };
    const l = list(all[i], []);
    const short = str(l[0]);
    const variant = str(l[1]);
    const long = str(l[2]);
    return { short: short, long: long !== "" ? long : (variant !== "" ? short + " (" + variant + ")" : short) };
}

export function layoutHud(layouts, index, settings) {
    if (!typeOn("layout", settings))
        return null;
    const n = layoutName(layouts, index);
    if (n.long === "")
        return null;
    return textHud("layout", "keyboard-layout", n.long);
}

export function powerProfileIcon(profile) {
    const p = str(profile);
    if (p === "power-saver") return "battery-profile-powersave";
    if (p === "performance") return "battery-profile-performance";
    return "speedometer";
}

// names: {"power-saver": "...", balanced: "...", performance: "..."} (translated by the caller).
export function powerProfileHud(profile, names, settings) {
    if (!typeOn("powerProfile", settings) || str(profile) === "")
        return null;
    const label = names && names[profile] ? names[profile] : str(profile);
    return textHud("powerProfile", powerProfileIcon(profile), label);
}

// ---- mode -----------------------------------------------------------------------------------

// The mode in force: replace only when asked for, possible (PulseAudioQt present) and not
// revoked by the user re-enabling Plasma's pop-ups.
export function effectiveMode(settings, replacePossible, revoked) {
    const osd = settings && settings.sources && settings.sources.osd ? settings.sources.osd : {};
    if (osd.enabled === false)
        return "off";
    if (osd.mode === "replace" && replacePossible && !revoked)
        return "replace";
    return "mirror";
}
