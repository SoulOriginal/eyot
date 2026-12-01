// SPDX-License-Identifier: GPL-3.0-or-later
//
// Do Not Disturb (settings sources.dnd): Plasma's notification inhibition.
// The first value is taken silently; every later change shows a flash (moon glyph) when
// sources.dnd.flash is on. While on, `dnd` in the environment puts the moon into the status
// cluster and suppresses alerts. DoNotDisturb.qml calls `setInhibited`.

import QtQuick
import ".."

EyotSource {
    id: dnd

    sourceId: "dnd"

    // null until the first value arrived.
    property var inhibited: null

    environment: ({ dnd: dnd.inhibited === true })

    function setInhibited(value) {
        const on = value === true;
        const first = dnd.inhibited === null;
        if (!first && on === dnd.inhibited)
            return "";
        dnd.inhibited = on;
        if (first || dnd.sourceSettings.flash === false)
            return "";
        return dnd.flash({
            kind: "status",
            mergeKey: "eyot.dnd",
            leading: { type: "glyph", value: "moon" },
            title: on ? qsTr("Do Not Disturb on") : qsTr("Do Not Disturb off")
        });
    }

    // The service went away: the state is unknown again (the next value is taken silently).
    function lost() {
        dnd.inhibited = null;
    }
}
