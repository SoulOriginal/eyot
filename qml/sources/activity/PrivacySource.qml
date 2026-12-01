// SPDX-License-Identifier: GPL-3.0-or-later
//
// Microphone, camera and screen capture (settings sources.privacy): the privacy
// dots and the three-part status cluster (environment `privacy`, `sharing`), one `privacy`
// activity for microphone and camera and one `recording` activity for screen capture.
// Events come from the PipeWire graph (PipeWireMonitor, optional build dependency); without it
// the desktop portal's screen-cast status notifier item tells about screen sharing.
// Classification in privacy.mjs.

import QtQuick
import Eyot.Host
import ".."
import "privacy.mjs" as Privacy
import "ops.mjs" as Ops

EyotSource {
    id: privacy

    sourceId: "privacy"

    // {capture, screen}: what is on the island now.
    property var shown: ({ capture: null, screen: null })
    // Status notifier items that belong to the screen-cast portal (fallback).
    property var portalItems: ({})
    readonly property bool usePipeWire: privacy.monitor.supported && privacy.monitor.connected
    readonly property bool useFallback: privacy.enabled
                                        && (!privacy.monitor.supported || (!privacy.monitor.connected && privacy.monitor.error !== ""))

    function recompute() {
        let usage;
        if (privacy.usePipeWire)
            usage = Privacy.classify(privacy.monitor.nodes, privacy.monitor.links, { ownPid: privacy.monitor.ownPid });
        else
            usage = { microphone: [], camera: [], screen: Object.keys(privacy.portalItems).length ? [qsTr("Desktop portal")] : [] };
        const p = Privacy.plan(Privacy.filtered(usage, privacy.sourceSettings));
        if (JSON.stringify(p.environment) !== JSON.stringify(privacy.environment))
            privacy.environment = p.environment;
        Ops.apply(privacy, Privacy.diff(privacy.shown, p.shown));
        privacy.shown = p.shown;
    }

    onClosed: (id, reason) => {
        // Dismissed or expired: shown again on the next change of the graph.
        const local = Ops.localIdOf(privacy.sourceId, id);
        if (local !== "" && privacy.shown[local]) {
            const s = Object.assign({}, privacy.shown);
            s[local] = null;
            privacy.shown = s;
        }
    }
    onSourceSettingsChanged: privacy.recompute()
    onUsePipeWireChanged: privacy.recompute()

    readonly property PipeWireMonitor monitor: PipeWireMonitor {
        enabled: privacy.enabled
        onGraphChanged: privacy.recompute()
        onErrorChanged: if (error !== "") Host.report("privacy", "PipeWire: " + error)
    }

    // ---- fallback: the portal's status notifier item ----------------------------------------
    function checkItem(item) {
        const parsed = Privacy.parseItem(item);
        if (!parsed)
            return;
        privacy.peers.processOf(parsed.service, (pid, program) => {
            if (!privacy.useFallback || !Privacy.isScreencastProgram(program))
                return;
            const items = Object.assign({}, privacy.portalItems);
            items[item] = parsed.service;
            privacy.portalItems = items;
            privacy.recompute();
        });
    }
    function dropItem(item) {
        if (!privacy.portalItems[item])
            return;
        const items = Object.assign({}, privacy.portalItems);
        delete items[item];
        privacy.portalItems = items;
        privacy.recompute();
    }

    readonly property BusPeers peers: BusPeers {}

    readonly property DBusWatch statusItems: DBusWatch {
        enabled: privacy.useFallback
        service: "org.kde.StatusNotifierWatcher"
        path: "/StatusNotifierWatcher"
        interfaceName: "org.kde.StatusNotifierWatcher"
        signalNames: ["StatusNotifierItemRegistered", "StatusNotifierItemUnregistered"]
        watchProperties: true
        onSignalReceived: (name, args) => {
            if (name === "StatusNotifierItemRegistered")
                privacy.checkItem(String(args[0]));
            else
                privacy.dropItem(String(args[0]));
        }
        onPropertiesUpdated: changed => {
            const list = changed.RegisteredStatusNotifierItems;
            if (!Array.isArray(list) && !(list && list.length !== undefined))
                return;
            for (let i = 0; i < list.length; ++i)
                privacy.checkItem(String(list[i]));
        }
        onAvailableChanged: if (!available && Object.keys(privacy.portalItems).length) {
            privacy.portalItems = {};
            privacy.recompute();
        }
    }

    Component.onCompleted: privacy.recompute()
}
