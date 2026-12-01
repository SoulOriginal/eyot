// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sound output (settings sources.audioOutput): a flash when the default output
// changes ("Sound: Headphones"), also when the jack switches the port of the same device.
// AudioOutput.qml feeds `outputChanged`; the rules are in audiooutput.mjs.

import QtQuick
import ".."
import "audiooutput.mjs" as A

EyotSource {
    id: audio

    sourceId: "audioOutput"

    // Injected in tests; ms since the epoch.
    property var clock: () => Date.now()
    property real startedAt: 0
    readonly property var options: A.optionsOf(audio.sourceSettings,
                                               audio.settings && audio.settings.sources ? audio.settings.sources.bluetooth : null)

    // output, previous: AudioOutputWatch maps; reason "device" or "port". Returns whether it
    // was shown.
    function outputChanged(output, previous, reason) {
        if (!A.shouldShow(output, reason, { sinceStart: audio.clock() - audio.startedAt, options: audio.options }))
            return false;
        const l = A.labelsOf(output, reason);
        audio.flash({
            kind: "status",
            mergeKey: "eyot.audioOutput",
            icon: A.iconOf(output),
            title: qsTr("Sound: %1").arg(l.title),
            subtitle: l.detail
        });
        return audio.lastError === "";
    }

    Component.onCompleted: audio.startedAt = audio.clock()
}
