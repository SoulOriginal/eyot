// SPDX-License-Identifier: GPL-3.0-or-later
//
// The system sources without the bus (OsdCore, DndCore, BatteryCore): invented events in, model
// calls out (a recording fake model), environment contributions, modes and settings.

import QtQuick
import QtTest

import "../../qml/sources/system"
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "SystemSources"

    property real fakeNow: 100000

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) { record({ op: "show", props: props, caller: caller }); return props.id; }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-1"; }
        function list(caller) { return []; }
    }

    Component { id: osdComponent; OsdCore {} }
    Component { id: dndComponent; DndCore {} }
    Component { id: batteryComponent; BatteryCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function make(component, settings, extra) {
        fakeModel.calls = [];
        const o = createTemporaryObject(component, test, Object.assign({
            model: fakeModel, settings: settings || settingsWith(), clock: () => test.fakeNow
        }, extra || {}));
        verify(o !== null);
        return o;
    }

    function flashes() {
        return fakeModel.calls.filter(c => c.op === "flash");
    }

    function init() {
        fakeNow = 100000;
    }

    // ---- OSD ------------------------------------------------------------------------------

    function test_osd_mirror_mode() {
        const o = make(osdComponent);
        compare(o.mode, "mirror");
        o.mirrorProgress("audio-volume-high", 95, 100, "");
        o.mirrorText("audio-volume-muted", "Звук выключен");
        o.mirrorText("input-touchpad-off", "Touchpad off");          // not mirrored
        const f = flashes();
        compare(f.length, 2);
        compare(f[0].caller, "builtin:osd");
        compare(f[0].props.progress, 0.95);
        compare(f[1].props.title, "Звук выключен");
        // first-party events are ignored in mirror mode
        o.sinkChanged(40, false);
        o.brightnessChanged(5000, 10000, "brightness_key");
        o.layoutsListed([["us", "", "English (US)"], ["de", "", "German"]]);
        o.layoutChanged(1);
        compare(flashes().length, 2);
    }

    function test_osd_per_hud_switches() {
        const o = make(osdComponent, settingsWith(s => { s.sources.osd.huds = ["brightness"]; }));
        o.mirrorProgress("audio-volume-high", 50, 100, "");
        o.mirrorProgress("video-display-brightness", 50, 100, "");
        compare(flashes().length, 1);
        compare(flashes()[0].props.icon, "video-display-brightness");
    }

    function test_osd_replace_needs_pulseaudio() {
        const s = settingsWith(x => { x.sources.osd.mode = "replace"; });
        compare(make(osdComponent, s, { replacePossible: false }).mode, "mirror");
        compare(make(osdComponent, s, { replacePossible: true }).mode, "replace");
    }

    function test_osd_replace_mode_keys_only() {
        const o = make(osdComponent, settingsWith(s => { s.sources.osd.mode = "replace"; }),
                       { replacePossible: true });
        verify(o.replacing);
        o.mirrorProgress("audio-volume-high", 95, 100, "");              // mirror ignored
        fakeNow += 2000;                                                   // after the settle window
        o.sinkChanged(40, false);                                          // a mixer, no key: nothing
        compare(flashes().length, 0);
        o.shortcutPressed("kmix", "decrease_volume");
        fakeNow += 30;
        o.sinkChanged(35, false);
        o.shortcutPressed("kmix", "mute");
        o.sinkChanged(35, true);
        o.shortcutPressed("kmix", "mic_mute");
        o.sourceChanged(0, true);
        const f = flashes();
        compare(f.length, 3);
        compare(f[0].props.progress, 0.35);
        compare(f[1].props.icon, "audio-volume-muted");
        compare(f[1].props.title, "Muted");
        compare(f[2].props.icon, "microphone-sensitivity-muted");
        // a default-device switch settles again
        o.defaultDeviceChanged();
        o.shortcutPressed("kmix", "increase_volume");
        o.sinkChanged(50, false);
        compare(flashes().length, 3);
    }

    function test_osd_replace_every_change_without_keys_only() {
        const o = make(osdComponent, settingsWith(s => {
            s.sources.osd.mode = "replace";
            s.sources.osd.keysOnly = false;
        }), { replacePossible: true });
        o.sinkChanged(40, false);                                          // inside the settle window
        compare(flashes().length, 0);
        fakeNow += 1500;
        o.sinkChanged(45, false);
        compare(flashes().length, 1);
    }

    function test_osd_replace_brightness_layout_profile() {
        const o = make(osdComponent, settingsWith(s => { s.sources.osd.mode = "replace"; }),
                       { replacePossible: true });
        fakeNow += 2000;
        o.brightnessChanged(9500, 10000, "brightness_key");
        o.brightnessChanged(3000, 10000, "profile_brightness");            // automatic: nothing
        o.layoutsListed([["us", "", "English (US)"], ["ru", "", "Russian"]]);
        o.layoutChanged(1);
        o.powerProfileChanged("power-saver");                              // no shortcut: nothing
        o.shortcutPressed("org_kde_powerdevil", "powerProfile");
        o.powerProfileChanged("power-saver");
        o.shortcutPressed("org_kde_powerdevil", "Increase Keyboard Brightness");
        o.keyboardBrightnessChanged(1, 2);
        const f = flashes();
        compare(f.map(c => c.props.icon).join(","),
                "video-display-brightness,keyboard-layout,battery-profile-powersave,input-keyboard-brightness");
        compare(f[1].props.title, "Russian");
        compare(f[2].props.title, "Power Save");
        compare(f[3].props.progress, 0.5);
    }

    function test_osd_layout_status_in_both_modes() {
        const o = make(osdComponent);
        compare(o.environment.status, undefined);
        o.layoutsListed([["us", "", "English (US)"], ["ru", "", "Russian"]]);
        o.layoutIndex = 0;
        compare(o.environment.status.layout, "us");
        compare(o.environment.status.layoutCount, 2);
        o.layoutChanged(1);
        compare(o.environment.status.layout, "ru");
    }

    function test_osd_user_reenabled_falls_back_until_asked_again() {
        const replace = settingsWith(s => { s.sources.osd.mode = "replace"; });
        const o = make(osdComponent, replace, { replacePossible: true });
        compare(o.mode, "replace");
        o.userReenabled();
        compare(o.mode, "mirror");
        o.settings = replace;                                              // still "replace": stays mirror
        compare(o.mode, "mirror");
        o.settings = settingsWith();                                       // the user chose mirror ...
        compare(o.revoked, false);
        o.settings = replace;                                              // ... and replace again
        compare(o.mode, "replace");
    }

    // ---- Do Not Disturb -------------------------------------------------------------------

    function test_dnd() {
        const d = make(dndComponent);
        compare(d.environment.dnd, false);
        d.setInhibited(true);                                          // first value: silent
        compare(d.environment.dnd, true);
        compare(flashes().length, 0);
        d.setInhibited(true);                                          // no change
        d.setInhibited(false);
        d.setInhibited(true);
        const f = flashes();
        compare(f.length, 2);
        compare(f[0].props.title, "Do Not Disturb off");
        compare(f[1].props.title, "Do Not Disturb on");
        compare(f[1].props.leading.value, "moon");
        compare(f[1].props.kind, "status");
        compare(f[1].caller, "builtin:dnd");
        d.lost();
        d.setInhibited(false);                                         // after a restart: silent
        compare(flashes().length, 2);
    }

    function test_dnd_without_flash() {
        const d = make(dndComponent, settingsWith(s => { s.sources.dnd.flash = false; }));
        d.setInhibited(false);
        d.setInhibited(true);
        compare(flashes().length, 0);
        compare(d.environment.dnd, true);
    }

    // ---- battery --------------------------------------------------------------------------

    function dev(level, state, extra) {
        return Object.assign({ IsPresent: true, Type: 2, Percentage: level, State: state,
                               TimeToEmpty: 0, TimeToFull: 0 }, extra || {});
    }

    function test_battery_absent() {
        const b = make(batteryComponent);
        b.propertiesChanged({ IsPresent: false, Type: 0, Percentage: 0, State: 0 });
        compare(b.environment.status, undefined);
        compare(fakeModel.calls.length, 0);
    }

    function test_battery_flashes_and_status() {
        const b = make(batteryComponent);
        b.propertiesChanged(dev(55, 2, { TimeToEmpty: 7200 }));
        compare(b.environment.status.battery.show, true);
        compare(b.environment.status.battery.level, 0.55);
        b.propertiesChanged(dev(55, 1, { TimeToFull: 3900 }));
        b.propertiesChanged(dev(100, 4));
        const f = flashes();
        compare(f.length, 2);
        compare(f[0].props.title, "Charging · 55 %");
        compare(f[0].props.subtitle, "1 h 05 min until full");
        compare(f[0].props.leading.type, "ring");
        compare(f[1].props.title, "Fully charged");
        compare(b.environment.status.battery.show, false);
    }

    function test_battery_low_activity() {
        const b = make(batteryComponent);
        b.propertiesChanged(dev(21, 2));
        b.propertiesChanged(dev(19, 2));
        b.propertiesChanged(dev(9, 2, { TimeToEmpty: 1500 }));
        b.propertiesChanged(dev(8, 2));
        b.propertiesChanged(dev(4, 2));
        b.propertiesChanged(dev(4, 1));
        const ops = fakeModel.calls.map(c => c.op + (c.id ? ":" + c.id : (c.props && c.props.id ? ":" + c.props.id : "")));
        compare(ops.join(","), "flash,show:eyot.battery.low,update:eyot.battery.low,show:eyot.battery.low,flash,end:eyot.battery.low");
        const shows = fakeModel.calls.filter(c => c.op === "show");
        compare(shows[0].props.priority, "high");
        compare(shows[0].props.sticky, true);
        compare(shows[0].props.subtitle, "9 % · 25 min left");
        compare(shows[0].props.alert, undefined);
        compare(shows[1].props.priority, "critical");
        compare(shows[1].props.alert, true);
    }

    function test_battery_thresholds_from_settings() {
        const b = make(batteryComponent, settingsWith(s => { s.sources.battery.thresholds = [40]; }));
        b.propertiesChanged(dev(45, 2));
        b.propertiesChanged(dev(39, 2));
        b.propertiesChanged(dev(5, 2));
        compare(fakeModel.calls.map(c => c.op).join(","), "flash");
    }

    function test_battery_priority_override() {
        const b = make(batteryComponent, settingsWith(s => { s.priorities.sources = { battery: "low" }; }));
        b.propertiesChanged(dev(9, 2));
        compare(fakeModel.calls[0].props.priority, "low");
    }
}
