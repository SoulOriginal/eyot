// SPDX-License-Identifier: GPL-3.0-or-later
//
// Timer (settings sources.timer). Host-managed timers live in the model: started
// from the idle card, with `eyotctl timer` or with Show (kind timer, countdown, no actions);
// their card has "+1 min", Pause/Resume and Cancel, the wheel adds or takes minutes. When one
// finishes the model alerts (the card opens over fullscreen windows); this source adds the
// optional desktop event sound (sources.timer.sound, off by default).

import QtQuick
import Eyot.Host
import ".."
import "timer.mjs" as Timer

EyotSource {
    id: timer

    sourceId: "timer"

    // Finished timers already announced.
    property var announced: []

    // The model reports every finished timer, also one hidden behind more important activities.
    readonly property Connections modelLink: Connections {
        target: timer.model
        function onTimerFinished(id) {
            if (timer.announced.indexOf(id) >= 0)
                return;
            timer.announced = Timer.remember(timer.announced, [id]);
            if (timer.enabled && timer.sourceSettings.sound === true && timer.sound.available)
                timer.sound.play("alarm-clock-elapsed", qsTr("Timer finished"));
        }
    }

    readonly property EventSound sound: EventSound {
        Component.onCompleted: Host.setFeature("canberra", available)
    }
}
