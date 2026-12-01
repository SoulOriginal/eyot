// SPDX-License-Identifier: GPL-3.0-or-later
//
// Invented presentations for the settings preview (the island view's input): what
// the island looks like when idle, with one or two activities, a HUD and a card.
// Pure module: time is an argument.

const STATUS = { mic: false, camera: false, screen: false, dnd: false, layout: "us", layoutCount: 2,
                 battery: { level: 0.64, charging: false, show: false } };

function media(playing) {
    return { id: "eyot.media", kind: "media", title: "Evening Tide", subtitle: "The Paper Boats",
             playing: playing !== false, progress: 0.42, position: 92000, length: 219000,
             actions: [{ id: "previous", icon: "media-skip-backward" },
                       { id: "playpause", icon: "media-playback-pause" },
                       { id: "next", icon: "media-skip-forward" }] };
}

function timer(now) {
    return { id: "preview.timer", kind: "timer", title: qsTr("Tea"), subtitle: qsTr("Green"), countdown: now + 272000,
             actions: [{ id: "add", label: qsTr("+1 min") }, { id: "cancel", label: qsTr("Cancel"), style: "destructive" }] };
}

function copy() {
    return { id: "preview.copy", kind: "progress", title: qsTr("Copying photos"), subtitle: qsTr("%1 of %2").arg(214).arg(512),
             body: qsTr("Copying to the external drive."), progress: 0.42,
             actions: [{ id: "stop", label: qsTr("Stop"), style: "destructive" }] };
}

export const SCENARIOS = ["idle", "media", "timer", "two", "hud", "card"];

export function presentation(name, now) {
    switch (name) {
    case "media":
        return { view: "compact", primary: media(), status: STATUS };
    case "timer":
        return { view: "compact", primary: timer(now), status: STATUS };
    case "two":
        return { view: "minimal", primary: media(), secondaries: [timer(now)], status: STATUS };
    case "hud":
        return { view: "hud", primary: media(), transient: { id: "eyot.hud.volume", kind: "hud", mergeKey: "hud.volume",
                 icon: "audio-volume-high", progress: 0.6, updated: now }, status: STATUS };
    case "card":
        return { view: "expanded", expandMode: "pinned", primary: copy(), card: copy(), status: STATUS };
    }
    return { view: "idle", status: STATUS };
}
