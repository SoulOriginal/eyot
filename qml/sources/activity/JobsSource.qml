// SPDX-License-Identifier: GPL-3.0-or-later
//
// Job progress (settings sources.jobs): com.canonical.Unity.LauncherEntry Update
// broadcasts become one ongoing `progress` activity per application, named after its desktop
// entry. No update for `expiry` seconds → the activity expires; the sender leaving the bus ends
// it. Logic in jobs.mjs.

import QtQuick
import Eyot.Host
import ".."
import "jobs.mjs" as Jobs
import "ops.mjs" as Ops

EyotSource {
    id: jobs

    sourceId: "jobs"

    property var state: Jobs.createState()
    readonly property real expiry: typeof jobs.sourceSettings.expiry === "number" ? jobs.sourceSettings.expiry : 10

    function received(sender, appUri, properties) {
        const r = Jobs.update(jobs.state, sender, appUri, properties,
                              { now: Date.now(), expiry: jobs.expiry, info: uri => jobs.entries.lookup(uri),
                                mediaApps: jobs.model && jobs.model.environment ? jobs.model.environment.mediaApps : [] });
        jobs.state = r.state;
        Ops.apply(jobs, r.ops);
        jobs.peers.names = Jobs.senders(jobs.state);
    }

    onClosed: (id, reason) => {
        const local = Ops.localIdOf(jobs.sourceId, id);
        if (local !== "")
            jobs.state = Jobs.closed(jobs.state, local, reason).state;
    }

    readonly property DesktopEntries entries: DesktopEntries {}

    readonly property BusPeers peers: BusPeers {
        onVanished: name => {
            const r = Jobs.senderGone(jobs.state, name);
            jobs.state = r.state;
            Ops.apply(jobs, r.ops);
            jobs.peers.names = Jobs.senders(jobs.state);
        }
    }

    readonly property DBusWatch launcher: DBusWatch {
        enabled: jobs.enabled
        interfaceName: "com.canonical.Unity.LauncherEntry"
        signalNames: ["Update"]
        onSignalReceived: (name, args, info) => {
            if (args.length >= 2)
                jobs.received(info.sender, String(args[0]), args[1]);
        }
    }
}
