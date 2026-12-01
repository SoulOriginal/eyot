// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sound output from the audio server: the default output and its active port
// through PulseAudioQt (optional build dependency; without it the source stays quiet and
// Diagnostics says why).

import QtQuick
import Eyot.Host

AudioOutputCore {
    id: source

    readonly property AudioOutputWatch watch: AudioOutputWatch {
        id: output
        enabled: source.enabled
        onOutputChanged: (current, previous, reason) => source.outputChanged(current, previous, reason)
    }

    Component.onCompleted: {
        if (!output.available)
            Host.report("audioOutput", "the sound output needs PulseAudioQt at build time");
    }
}
