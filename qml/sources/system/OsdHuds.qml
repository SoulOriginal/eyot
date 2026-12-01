// SPDX-License-Identifier: GPL-3.0-or-later
//
// OSD HUDs on the bus: the watches that feed OsdCore. Every watch is
// enabled only in the mode that needs it, so mirror mode holds two signal subscriptions and the
// keyboard-layout watch, nothing else. Nothing polls.

import QtQuick
import Eyot.Host

OsdCore {
    id: huds

    replacePossible: osdSwitch.available && audio.available
    revoked: (Host.savedState || {}).osdReplaceRevoked === true

    onRevokedChanged: {
        const saved = Object.assign({}, Host.savedState || {});
        if ((saved.osdReplaceRevoked === true) !== huds.revoked) {
            saved.osdReplaceRevoked = huds.revoked;
            Host.saveState(saved);
        }
        if (huds.revoked)
            Host.report("osd", qsTr("Plasma's pop-ups were turned back on: replace mode is paused until it is chosen again"));
    }
    onReplacingChanged: {
        if (huds.replacing)
            huds.settle();
    }
    Component.onCompleted: {
        Host.setFeature("pulseaudio", audio.available);
        if (huds.sourceSettings.mode === "replace" && !huds.replacePossible)
            Host.report("osd", qsTr("replace mode needs PulseAudioQt at build time; mirror mode is used"));
    }

    // Holds Plasma's OSD off while replace mode is on; restores it otherwise (and on quit).
    readonly property PlasmaOsdSwitch osdSwitch: PlasmaOsdSwitch {
        replace: huds.replacing
        onUserReenabled: huds.userReenabled()
        onErrorChanged: if (error !== "") Host.report("osd", error)
    }

    // ---- mirror -----------------------------------------------------------------------------
    readonly property DBusWatch mirrorSignals: DBusWatch {
        enabled: huds.mode === "mirror"
        service: "org.kde.plasmashell"
        path: "/org/kde/osdService"
        interfaceName: "org.kde.osdService"
        signalNames: ["osdProgress", "osdText"]
        onSignalReceived: (name, args) => {
            if (name === "osdProgress" && args.length >= 4)
                huds.mirrorProgress(String(args[0]), Number(args[1]), Number(args[2]), String(args[3]));
            else if (name === "osdText" && args.length >= 2)
                huds.mirrorText(String(args[0]), String(args[1]));
        }
    }

    // ---- replace: audio, shortcuts, brightness, keyboard brightness, power profile ------------
    readonly property AudioVolumeWatch audio: AudioVolumeWatch {
        enabled: huds.replacing
        onSinkChanged: (percent, muted) => huds.sinkChanged(percent, muted)
        onSourceChanged: (percent, muted) => huds.sourceChanged(percent, muted)
        onDefaultDeviceChanged: huds.defaultDeviceChanged()
    }

    readonly property DBusWatch shortcutSignals: DBusWatch {
        enabled: huds.replacing && huds.keysOnly
        service: "org.kde.kglobalaccel"
        path: ""
        interfaceName: "org.kde.kglobalaccel.Component"
        signalNames: ["globalShortcutPressed"]
        onSignalReceived: (name, args) => {
            if (args.length >= 2)
                huds.shortcutPressed(String(args[0]), String(args[1]));
        }
    }

    // Maximum brightness per display, from the display objects and BrightnessRangeChanged.
    property var _brightnessMax: ({})
    readonly property DBusWatch brightnessSignals: DBusWatch {
        id: brightnessWatch
        enabled: huds.replacing
        service: "org.kde.ScreenBrightness"
        path: "/org/kde/ScreenBrightness"
        interfaceName: "org.kde.ScreenBrightness"
        signalNames: ["BrightnessChanged", "BrightnessRangeChanged"]
        onSignalReceived: (name, args) => {
            const display = String(args[0]);
            if (name === "BrightnessRangeChanged") {
                huds._brightnessMax = Object.assign({}, huds._brightnessMax, { [display]: Number(args[1]) });
                return;
            }
            const value = Number(args[1]);
            const context = String(args[3]);
            const max = huds._brightnessMax[display];
            if (max > 0) {
                huds.brightnessChanged(value, max, context);
                return;
            }
            if (!/^[A-Za-z0-9_]+$/.test(display))
                return;
            brightnessWatch.callAt("/org/kde/ScreenBrightness/" + display, "org.freedesktop.DBus.Properties", "Get",
                                   ["org.kde.ScreenBrightness.Display", "MaxBrightness"], "ss", (error, values) => {
                if (error || values.length < 1 || !(Number(values[0]) > 0))
                    return;
                huds._brightnessMax = Object.assign({}, huds._brightnessMax, { [display]: Number(values[0]) });
                huds.brightnessChanged(value, Number(values[0]), context);
            });
        }
    }

    property int _keyboardMax: 0
    readonly property DBusWatch keyboardBrightnessSignals: DBusWatch {
        id: keyboardWatch
        enabled: huds.replacing
        service: "org.kde.Solid.PowerManagement"
        path: "/org/kde/Solid/PowerManagement/Actions/KeyboardBrightnessControl"
        interfaceName: "org.kde.Solid.PowerManagement.Actions.KeyboardBrightnessControl"
        signalNames: ["keyboardBrightnessChanged", "keyboardBrightnessMaxChanged"]
        onSignalReceived: (name, args) => {
            if (name === "keyboardBrightnessMaxChanged") {
                huds._keyboardMax = Number(args[0]) || 0;
            } else if (huds._keyboardMax > 0) {
                huds.keyboardBrightnessChanged(Number(args[0]), huds._keyboardMax);
            } else {
                const value = Number(args[0]);
                keyboardWatch.call("keyboardBrightnessMax", [], "", (error, values) => {
                    if (error || values.length < 1)
                        return;
                    huds._keyboardMax = Number(values[0]) || 0;
                    if (huds._keyboardMax > 0)
                        huds.keyboardBrightnessChanged(value, huds._keyboardMax);
                });
            }
        }
    }

    readonly property DBusWatch powerProfileSignals: DBusWatch {
        enabled: huds.replacing
        service: "org.kde.Solid.PowerManagement"
        path: "/org/kde/Solid/PowerManagement/Actions/PowerProfile"
        interfaceName: "org.kde.Solid.PowerManagement.Actions.PowerProfile"
        signalNames: ["currentProfileChanged"]
        onSignalReceived: (name, args) => huds.powerProfileChanged(String(args[0]))
    }

    // ---- keyboard layouts (both modes) ------------------------------------------------------
    readonly property DBusWatch layoutSignals: DBusWatch {
        id: keyboardLayouts
        service: "org.kde.keyboard"
        path: "/Layouts"
        interfaceName: "org.kde.KeyboardLayouts"
        signalNames: ["layoutChanged", "layoutListChanged"]
        onSignalReceived: (name, args) => {
            if (name === "layoutChanged")
                huds.layoutChanged(Number(args[0]));
            else
                keyboardLayouts.refresh();
        }
        onAvailableChanged: if (available) refresh()

        function refresh() {
            keyboardLayouts.call("getLayoutsList", [], "", (error, values) => {
                if (!error && values.length > 0)
                    huds.layoutsListed(values[0]);
            });
            keyboardLayouts.call("getLayout", [], "", (error, values) => {
                if (!error && values.length > 0)
                    huds.layoutIndex = Number(values[0]);
            });
        }
    }
}
