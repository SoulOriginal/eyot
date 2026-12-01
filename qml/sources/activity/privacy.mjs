// SPDX-License-Identifier: GPL-3.0-or-later
//
// Microphone, camera and screen capture: classification of a PipeWire graph
// snapshot and the activities and environment it leads to. Pure module; the PipeWire listener
// (PipeWireMonitor) hands over {nodes, links} and the source applies the plan.
//
// nodes: [{id, mediaClass, state, appName, appId, binary, pid, nodeName, description,
//          deviceApi, portalAppId, monitor, captureSink, virtual}]
// links: [{id, output, input}]  (node ids)

// Programs whose capture streams are not the user's activity: the desktop shell (window
// previews, level meters), the portal (preview in its own dialog), the media daemons.
export const IGNORED_PROGRAMS = ["plasmashell", "xdg-desktop-portal-kde", "xdg-desktop-portal",
                                 "pipewire", "wireplumber", "pipewire-pulse"];
// Level meters of volume controls (they capture sources to draw peaks).
export const IGNORED_APP_IDS = ["org.PulseAudio.pavucontrol", "org.gnome.VolumeControl", "org.kde.kmixd",
                                "org.kde.plasma-pa", "org.kde.pulseaudio"];
export const CAMERA_APIS = ["v4l2", "libcamera"];

function startsWith(s, prefix) {
    return typeof s === "string" && s.indexOf(prefix) === 0;
}

function isAudioSource(n) {
    return startsWith(n.mediaClass, "Audio/Source") || n.mediaClass === "Audio/Duplex";
}

function isVideoSource(n) {
    return startsWith(n.mediaClass, "Video/Source");
}

function isCamera(n) {
    return CAMERA_APIS.indexOf(String(n.deviceApi || "")) >= 0;
}

// A capture stream that is not the user's activity.
export function ignored(n, options) {
    const o = options || {};
    if (!n) return true;
    if (o.ownPid > 0 && Number(n.pid) === o.ownPid) return true;
    if (n.monitor === true || n.captureSink === true) return true;
    if (IGNORED_PROGRAMS.indexOf(String(n.binary || "")) >= 0) return true;
    const appId = String(n.appId || "");
    for (let i = 0; i < IGNORED_APP_IDS.length; i++) {
        if (appId === IGNORED_APP_IDS[i] || appId.indexOf(IGNORED_APP_IDS[i] + ".") === 0) return true;
    }
    return false;
}

// Human name of the program behind a stream.
export function appName(n) {
    const candidates = [n.appName, n.portalAppId, n.binary, n.description, n.nodeName];
    for (let i = 0; i < candidates.length; i++) {
        const c = typeof candidates[i] === "string" ? candidates[i].trim() : "";
        if (c !== "") return c.length > 60 ? c.substring(0, 60) : c;
    }
    return qsTr("Unknown application");
}

function addUnique(list, name) {
    if (list.indexOf(name) < 0) list.push(name);
}

// → {microphone: [names], camera: [names], screen: [names]}, names in order of appearance.
export function classify(nodes, links, options) {
    const out = { microphone: [], camera: [], screen: [] };
    const byId = {};
    const ns = nodes || [];
    for (let i = 0; i < ns.length; i++) {
        if (ns[i] && ns[i].id !== undefined) byId[ns[i].id] = ns[i];
    }
    const ls = (links || []).slice().sort(function (a, b) { return a.id - b.id; });
    for (let i = 0; i < ls.length; i++) {
        const src = byId[ls[i].output];
        const dst = byId[ls[i].input];
        if (!src || !dst || dst.state !== "running" || ignored(dst, options)) continue;
        if (dst.mediaClass === "Stream/Input/Audio" && isAudioSource(src)) {
            addUnique(out.microphone, appName(dst));
        } else if (dst.mediaClass === "Stream/Input/Video" && isVideoSource(src)) {
            if (isCamera(src)) addUnique(out.camera, appName(dst));
            else addUnique(out.screen, appName(dst));
        }
    }
    return out;
}

// Applies the user's switches (sources.privacy.microphone/camera/screen).
export function filtered(usage, settings) {
    const s = settings || {};
    return {
        microphone: s.microphone === false ? [] : (usage.microphone || []).slice(),
        camera: s.camera === false ? [] : (usage.camera || []).slice(),
        screen: s.screen === false ? [] : (usage.screen || []).slice()
    };
}

function joinNames(names) {
    if (names.length <= 3) return names.join(", ");
    return names.slice(0, 3).join(", ") + " +" + (names.length - 3);
}

// The microphone/camera activity (one, merge key "privacy") or null.
export function captureActivity(usage) {
    const mic = usage.microphone.length > 0;
    const cam = usage.camera.length > 0;
    if (!mic && !cam) return null;
    const names = [];
    usage.camera.forEach(function (n) { addUnique(names, n); });
    usage.microphone.forEach(function (n) { addUnique(names, n); });
    const title = mic && cam ? qsTr("Camera and microphone in use") : cam ? qsTr("Camera in use") : qsTr("Microphone in use");
    return {
        kind: "privacy",
        priority: "low",
        mergeKey: "privacy",
        title: title,
        subtitle: joinNames(names),
        icon: cam ? "camera-web" : "audio-input-microphone"
    };
}

// The screen-capture activity or null.
export function screenActivity(usage) {
    if (usage.screen.length === 0) return null;
    return {
        kind: "recording",
        priority: "normal",
        mergeKey: "screen",
        title: qsTr("Screen is being captured"),
        subtitle: joinNames(usage.screen),
        icon: "media-record"
    };
}

export function environment(usage) {
    return {
        privacy: {
            microphone: usage.microphone.length > 0,
            camera: usage.camera.length > 0,
            screen: usage.screen.length > 0
        },
        sharing: usage.screen.length > 0
    };
}

function same(a, b) {
    return JSON.stringify(a) === JSON.stringify(b);
}

// Operations that take the shown activities from `before` to `after` (each {local: props|null}).
// → [{op: "show"|"update"|"end", localId, props?, options?}]
export function diff(before, after) {
    const ops = [];
    const keys = ["capture", "screen"];
    for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const a = before ? before[k] || null : null;
        const b = after ? after[k] || null : null;
        if (!a && b) ops.push({ op: "show", localId: k, props: b });
        else if (a && !b) ops.push({ op: "end", localId: k, options: { dismissAfter: 0 } });
        else if (a && b && !same(a, b)) ops.push({ op: "update", localId: k, props: b });
    }
    return ops;
}

// Everything the source needs for a usage: {environment, shown: {capture, screen}}.
export function plan(usage) {
    return {
        environment: environment(usage),
        shown: { capture: captureActivity(usage), screen: screenActivity(usage) }
    };
}

// ---- fallback without PipeWire: the desktop portal's status notifier item ------------------

// Programs whose status notifier items mean "the screen is being shared" (the KDE portal shows
// one for the whole screen-cast or remote-desktop session).
export const SCREENCAST_PROGRAMS = ["xdg-desktop-portal-kde"];

// "org.kde.StatusNotifierItem-12-3/StatusNotifierItem" or ":1.48/StatusNotifierItem" →
// {service, path}; null if malformed.
export function parseItem(item) {
    const s = String(item || "");
    const slash = s.indexOf("/");
    const service = slash < 0 ? s : s.substring(0, slash);
    const path = slash < 0 ? "/StatusNotifierItem" : s.substring(slash);
    if (!/^(:[0-9.]+|[A-Za-z_][A-Za-z0-9_.-]*)$/.test(service)) return null;
    if (!/^\/[A-Za-z0-9_/]*$/.test(path)) return null;
    return { service: service, path: path };
}

export function isScreencastProgram(program) {
    return SCREENCAST_PROGRAMS.indexOf(String(program || "")) >= 0;
}
