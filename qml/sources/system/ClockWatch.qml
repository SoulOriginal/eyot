// SPDX-License-Identifier: GPL-3.0-or-later
//
// Clock source (settings sources.clock): keeps the clock parts of the island right
// when the wall clock jumps (resume from suspend, NTP step, manual change). Timers run on the
// monotonic clock, so after such a jump the model re-arms its deadline and the views re-arm
// their minute timers; this source tells them by bumping `clockEpoch` in the environment.
// Nothing runs between jumps.

import QtQuick
import Eyot.Host
import ".."

EyotSource {
    id: clock

    sourceId: "clock"

    property int epoch: 0
    environment: ({ clockEpoch: clock.epoch })

    readonly property WallClock watch: WallClock {
        active: clock.enabled
        onChanged: clock.epoch += 1
    }
}
