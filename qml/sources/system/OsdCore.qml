// SPDX-License-Identifier: GPL-3.0-or-later
//
// OSD HUDs (settings sources.osd): the rules of the source without its
// bus connections, so tests drive it with invented events. OsdHuds.qml adds the D-Bus watches,
// Plasma's OSD switch and the audio watch and calls the handlers below.
//
// Mirror mode (default): Plasma's osdProgress/osdText signals become HUDs, keyed by icon name.
// Replace mode (explicit opt-in, needs PulseAudioQt): Plasma's OSD is switched off and the HUDs
// come from first-party events, shown only when the user caused them. The keyboard layout list
// also feeds the status cluster (short code when there is more than one layout).

import QtQuick
import ".."
import "osd.mjs" as Osd

EyotSource {
    id: osd

    sourceId: "osd"

    // ---- set by the wrapper -----------------------------------------------------------------
    // Replace mode can work: Plasma's OSD switch and the audio watch are built in.
    property bool replacePossible: false
    // The user turned Plasma's pop-ups back on while replace mode was on (never fight the user).
    property bool revoked: false
    // function() → Unix ms; tests inject a fake clock.
    property var clock: null

    // ---- derived ------------------------------------------------------------------------------
    readonly property string mode: Osd.effectiveMode(osd.settings, osd.replacePossible, osd.revoked)
    readonly property bool keysOnly: osd.sourceSettings.keysOnly !== false
    readonly property bool replacing: osd.mode === "replace"

    // Keyboard layouts as getLayoutsList() gives them, and the current index.
    property var layouts: []
    property int layoutIndex: -1
    readonly property var currentLayout: Osd.layoutName(osd.layouts, osd.layoutIndex)

    environment: osd.currentLayout.short !== ""
                 ? ({ status: { layout: osd.currentLayout.short, layoutCount: osd.layouts.length } })
                 : ({})

    // Shortcut times and the settle window (set on completion, when the clock is known).
    property var _keys: Osd.keyState(-Infinity)

    Component.onCompleted: osd._keys = Osd.keyState(osd.now())

    function now() {
        return osd.clock ? Number(osd.clock()) : Date.now();
    }

    function _show(hud) {
        if (hud)
            osd.flash(hud);
        return hud;
    }

    // ---- mirror mode ----------------------------------------------------------------------
    function mirrorProgress(icon, percent, maximumPercent, text) {
        if (osd.mode !== "mirror")
            return null;
        return osd._show(Osd.fromOsdProgress(icon, percent, maximumPercent, text, osd.settings));
    }

    function mirrorText(icon, text) {
        if (osd.mode !== "mirror")
            return null;
        return osd._show(Osd.fromOsdText(icon, text, osd.settings));
    }

    // ---- replace mode -----------------------------------------------------------------------
    // Must be called when replace mode starts (and the audio watch binds its devices).
    function settle() {
        osd._keys = Osd.onDeviceSwitch(osd._keys, osd.now());
    }

    function shortcutPressed(component, shortcut) {
        osd._keys = Osd.onShortcut(osd._keys, component, shortcut, osd.now());
    }

    function defaultDeviceChanged() {
        osd.settle();
    }

    function sinkChanged(percent, muted) {
        if (!osd.replacing || !Osd.changeShown(osd._keys, "sink", osd.now(), osd.keysOnly))
            return null;
        return osd._show(Osd.sinkHud(percent, muted, qsTr("Muted"), osd.settings));
    }

    function sourceChanged(percent, muted) {
        if (!osd.replacing || !Osd.changeShown(osd._keys, "source", osd.now(), osd.keysOnly))
            return null;
        return osd._show(Osd.sourceHud(percent, muted, qsTr("Microphone muted"), osd.settings));
    }

    function brightnessChanged(value, maximum, context) {
        if (!osd.replacing)
            return null;
        return osd._show(Osd.brightnessHud(value, maximum, context, osd.settings));
    }

    function keyboardBrightnessChanged(value, maximum) {
        if (!osd.replacing || !Osd.changeShown(osd._keys, "keyboardBrightness", osd.now(), osd.keysOnly))
            return null;
        return osd._show(Osd.keyboardBrightnessHud(value, maximum, osd.settings));
    }

    function powerProfileChanged(profile) {
        if (!osd.replacing || !Osd.changeShown(osd._keys, "powerProfile", osd.now(), osd.keysOnly))
            return null;
        const names = {
            "power-saver": qsTr("Power Save"),
            "balanced": qsTr("Balanced"),
            "performance": qsTr("Performance")
        };
        return osd._show(Osd.powerProfileHud(profile, names, osd.settings));
    }

    // ---- keyboard layouts (both modes: the status cluster) ----------------------------------
    function layoutsListed(list) {
        osd.layouts = list && typeof list.length === "number" ? Array.prototype.slice.call(list) : [];
    }

    // A layout switch; in replace mode also a HUD (Plasma reports every switch).
    function layoutChanged(index) {
        osd.layoutIndex = Number(index);
        if (!osd.replacing)
            return null;
        return osd._show(Osd.layoutHud(osd.layouts, osd.layoutIndex, osd.settings));
    }

    // ---- never fight the user ---------------------------------------------------------------
    function userReenabled() {
        osd.revoked = true;
    }

    // Asking for replace mode again (mirror → replace in the settings) clears the refusal.
    onSourceSettingsChanged: {
        if (osd.revoked && osd.sourceSettings.mode !== "replace")
            osd.revoked = false;
    }
}
