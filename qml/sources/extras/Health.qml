// SPDX-License-Identifier: GPL-3.0-or-later
//
// System health with its probe: HealthProbe reads free space and temperatures on a
// worker thread, only while the source is on (it is off by default) and only for the checks
// that are on.

import QtQuick
import Eyot.Host

HealthCore {
    id: source

    readonly property HealthProbe probe: HealthProbe {
        disks: source.enabled && source.diskOn
        temperatures: source.enabled && source.temperatureOn
        onDisksChecked: list => source.disksChecked(list)
        onTemperaturesChecked: list => source.temperaturesChecked(list)
    }
}
