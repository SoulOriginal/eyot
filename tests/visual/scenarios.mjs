// SPDX-License-Identifier: GPL-3.0-or-later
//
// Mock presentations for the visual harness: every view with invented content.
// `now` is a fixed time (ms) so clocks and countdowns render the same in every snapshot.

const STATUS = { mic: false, camera: false, screen: false, dnd: true, layout: "us", layoutCount: 3,
                 battery: { level: 0.64, charging: false, show: false } };

function timer(now) {
    return { id: "demo.tea", kind: "timer", title: "Tea", subtitle: "Green, 80 °C",
             countdown: now + 4 * 60000 + 32000, priority: "normal",
             actions: [{ id: "add", label: "+1 min" }, { id: "pause", label: "Pause", style: "toggle" },
                       { id: "cancel", label: "Cancel", style: "destructive" }] };
}

function media(assets, playing) {
    return { id: "eyot.media", kind: "media", title: "Night Drive", subtitle: "Synthetic Waves",
             image: assets + "/cover-dusk.jpg", playing: playing !== false, progress: 0.38,
             position: 83000, length: 218000,
             actions: [{ id: "previous", icon: "media-skip-backward" },
                       { id: "playpause", icon: playing === false ? "media-playback-start" : "media-playback-pause" },
                       { id: "next", icon: "media-skip-forward" }] };
}

function build(assets) {
    return {
        id: "demo.build", kind: "progress", title: "Exporting video", subtitle: "clip-04.webm",
        body: "Encoding 1080p at 60 fps. The file is written to the Videos folder when the export ends.",
        progress: 0.62, priority: "normal",
        actions: [{ id: "open", label: "Show" }, { id: "stop", label: "Stop", style: "destructive" }]
    };
}

function download() {
    return { id: "demo.download", kind: "progress", title: "Downloading", progress: 0.27, accent: "#ff64d2ff" };
}

function volume(now) {
    return { id: "eyot.hud.volume", kind: "hud", mergeKey: "hud.volume", icon: "audio-volume-high", progress: 0.65,
             updated: now };
}

function call() {
    return { id: "demo.call", kind: "call", title: "Incoming call", subtitle: "Alex Moreau", priority: "critical",
             icon: "call-start", accent: "#ff30d158",
             actions: [{ id: "decline", label: "Decline", style: "destructive" }, { id: "answer", label: "Answer" }] };
}

const PRIVACY = Object.assign({}, STATUS, { dots: true, mic: true, camera: true });

// the candidates card: every candidate, the primary first
function candidates(now, assets) {
    const row = (a, primary) => ({ id: a.id, kind: a.kind, title: a.title, subtitle: a.subtitle || "",
                                   leading: a.image ? { type: "image", value: a.image }
                                                    : { type: "glyph", value: a.kind === "timer" ? "timer" : "progress" },
                                   primary: primary });
    return [row(media(assets), true), row(timer(now), false), row(build(assets), false), row(download(), false)];
}

/** Scenarios in display order. Each: {name, presentation(now, assets), tokens?}. */
export const SCENARIOS = [
    { name: "idle", presentation: () => ({ view: "idle", status: STATUS }) },
    { name: "idle-clock", tokens: { idle: { mode: "clock" } }, presentation: () => ({ view: "idle", status: STATUS }) },
    { name: "idle-pill", tokens: { idle: { mode: "pill" } }, presentation: () => ({ view: "idle", status: STATUS }) },
    { name: "compact-timer", presentation: now => ({ view: "compact", primary: timer(now), status: STATUS }) },
    { name: "compact-media", presentation: (now, a) => ({ view: "compact", primary: media(a), status: STATUS }) },
    { name: "compact-progress", presentation: (now, a) => ({ view: "compact", primary: build(a), status: STATUS }) },
    { name: "minimal", presentation: (now, a) => ({ view: "minimal", primary: media(a), secondaries: [timer(now)], status: STATUS }) },
    { name: "minimal-two", presentation: (now, a) => ({ view: "minimal", primary: media(a),
                                                        secondaries: [timer(now), download()], status: STATUS }) },
    { name: "hud-volume", presentation: (now, a) => ({ view: "hud", primary: media(a), secondaries: [media(a)],
        transient: { id: "eyot.hud.volume", kind: "hud", mergeKey: "hud.volume", icon: "audio-volume-high", progress: 0.65, updated: now },
        status: STATUS }) },
    { name: "hud-brightness", presentation: now => ({ view: "hud",
        transient: { id: "eyot.hud.brightness", kind: "hud", mergeKey: "hud.brightness", icon: "video-display-brightness", progress: 0.4, updated: now },
        status: STATUS }) },
    { name: "hud-layout", presentation: now => ({ view: "hud",
        transient: { id: "eyot.hud.layout", kind: "hud", mergeKey: "hud.layout", icon: "keyboard-layout", title: "English (US)", updated: now },
        status: STATUS }) },
    { name: "expanded-standard", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: build(a),
                                                              card: build(a), overflow: 2, status: STATUS }) },
    { name: "expanded-timer", presentation: now => ({ view: "expanded", expandMode: "peek", primary: timer(now),
                                                      card: timer(now), status: STATUS }) },
    { name: "expanded-media", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: media(a),
                                                           card: media(a), status: STATUS }) },
    { name: "expanded-idle", presentation: () => ({ view: "expanded", expandMode: "pinned", idleCard: true, status: STATUS }) },
    { name: "compact-ended", presentation: () => ({ view: "compact", primary: {
        id: "demo.backup", kind: "progress", title: "Backup finished", state: "ended", endStatus: "success" }, status: STATUS }) },
    // "+N more" opened the list of candidates
    { name: "expanded-list", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: media(a),
                                                          listCard: candidates(now, a), status: STATUS }) },
    // A HUD while a card is open takes the card header
    { name: "expanded-hud", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: build(a),
                                                         card: build(a), hudInPlace: volume(now), status: STATUS }) },
    // A critical alert while a card is open is a banner in the header
    { name: "expanded-banner", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: media(a),
                                                            card: media(a), banner: call(), status: STATUS }) },
    // A HUD while a critical activity is primary takes the trailing part
    { name: "compact-critical-hud", presentation: now => ({ view: "compact", primary: call(), hudInPlace: volume(now),
                                                            status: STATUS }) },
    // Privacy dots outside the trailing edge of the pill line, in the top band of a card
    { name: "compact-privacy", presentation: (now, a) => ({ view: "compact", primary: media(a), status: PRIVACY }) },
    { name: "minimal-privacy", presentation: (now, a) => ({ view: "minimal", primary: media(a), secondaries: [timer(now)],
                                                            status: PRIVACY }) },
    { name: "expanded-privacy", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned", primary: media(a),
                                                             card: media(a), status: PRIVACY }) }
,
    // card regions: a critical ring with a low value, a count-up, a question, one action, a device
    { name: "expanded-critical", presentation: () => ({ view: "expanded", expandMode: "pinned", overflow: 4, status: PRIVACY,
        card: { id: "eyot.battery.low", kind: "status", priority: "critical", title: "Battery critically low",
                subtitle: "4 % · 12 min left", leading: { type: "glyph", value: "battery" },
                trailing: { type: "ring", value: 0.04 } } }) },
    { name: "expanded-recording", presentation: now => ({ view: "expanded", expandMode: "pinned", overflow: 4,
        status: Object.assign({}, STATUS, { dots: true, mic: true, screen: true }),
        card: { id: "demo.rec", kind: "recording", priority: "high", title: "Screen recording", accent: "#ffff453a",
                icon: "video-display", countup: now - 51000 } }) },
    { name: "expanded-question", presentation: () => ({ view: "expanded", expandMode: "pinned", overflow: 1, status: STATUS,
        card: { id: "demo.question", kind: "status", priority: "high", title: "New USB device", subtitle: "Keyboard · 1234:abcd",
                body: "Allow it to work as a keyboard on this computer?", icon: "drive-removable-media",
                actions: [{ id: "allow", label: "Allow" }, { id: "block", label: "Block", style: "destructive" }] } }) },
    { name: "expanded-vault", presentation: () => ({ view: "expanded", expandMode: "pinned", status: STATUS,
        card: { id: "eyot.vault.open", kind: "status", priority: "high", title: "Notes", subtitle: "Vault open",
                icon: "object-unlocked", actions: [{ id: "close", label: "Close", icon: "object-locked" }] } }) },
    // "Dismiss all" under the candidates card (with the privacy dots on its first row) and
    // as the second action of an activity card's bottom row
    { name: "expanded-list-dismiss", presentation: (now, a) => ({ view: "expanded", expandMode: "pinned",
        listCard: candidates(now, a), status: PRIVACY,
        dismissAll: { total: 4, dismissible: 4, kept: 0, button: true } }) },
    { name: "expanded-dismiss-all", presentation: () => ({ view: "expanded", expandMode: "pinned", overflow: 2, status: STATUS,
        dismissAll: { total: 3, dismissible: 3, kept: 0, button: true },
        card: { id: "demo.build", kind: "progress", title: "Build finished", subtitle: "eyot · 2 min 14 s",
                icon: "run-build", actions: [{ id: "open", label: "Open log" }] } }) },
    { name: "expanded-device", presentation: () => ({ view: "expanded", expandMode: "pinned", overflow: 2, status: STATUS,
        card: { id: "eyot.bluetooth.demo", kind: "device", title: "Headphones", subtitle: "Connected", icon: "audio-headphones",
                trailing: { type: "ring", value: 0.8 } } }) }
];

/** Transition sequences for motion checks: pairs of scenario names. */
export const TRANSITIONS = [
    ["idle", "compact-media"],
    ["compact-media", "minimal"],
    ["minimal", "compact-media"],
    ["compact-media", "hud-volume"],
    ["hud-volume", "compact-media"],
    ["compact-media", "expanded-media"],
    ["expanded-media", "compact-media"],
    ["compact-timer", "expanded-timer"],
    ["expanded-standard", "expanded-hud"],
    ["minimal", "expanded-media"],
    ["compact-timer", "idle"]
];

export function find(name) {
    for (const s of SCENARIOS) {
        if (s.name === name)
            return s;
    }
    return null;
}

/** A deep copy of a preset with token overrides merged in (one level of groups). */
export function withTokens(preset, tokens) {
    const copy = JSON.parse(JSON.stringify(preset || {}));
    if (!tokens)
        return copy;
    copy.tokens = copy.tokens || {};
    for (const group of Object.keys(tokens)) {
        copy.tokens[group] = Object.assign({}, copy.tokens[group] || {}, tokens[group]);
    }
    return copy;
}
