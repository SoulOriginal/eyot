// SPDX-License-Identifier: GPL-3.0-or-later
//
// Displays: the screens the compositor offers (ScreenWatch: QGuiApplication's
// screenAdded and screenRemoved). No bus, nothing runs between changes.

import QtQuick
import Eyot.Host

DisplayCore {
    id: source

    readonly property ScreenWatch watch: ScreenWatch {
        id: outputs
        onScreensChanged: source.screensChanged(outputs.screens)
    }

    Component.onCompleted: source.screensChanged(outputs.screens)
}
