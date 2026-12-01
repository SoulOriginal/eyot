// SPDX-License-Identifier: GPL-3.0-or-later
//
// Night Light without the bus: nightlight.mjs and NightLightCore with a recording
// fake model, fed with KWin-like property changes (one property per signal, as KWin sends them).

import QtQuick
import QtTest

import "../../qml/sources/extras"
import "../../qml/sources/extras/nightlight.mjs" as N
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "ExtrasNightLight"

    // 2026-01-01 19:30:00 UTC and a 30 min transition.
    readonly property real evening: 1767295800
    readonly property var dayState: ({
        available: true, enabled: true, running: true, inhibited: false, daylight: true, mode: 1,
        currentTemperature: 6500, targetTemperature: 6500,
        previousTransitionDateTime: 1767245400, previousTransitionDuration: 1800000,
        scheduledTransitionDateTime: test.evening, scheduledTransitionDuration: 1800000
    })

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

    Component { id: coreComponent; NightLightCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function make(settings) {
        fakeModel.calls = [];
        const o = createTemporaryObject(coreComponent, test, {
            model: fakeModel, settings: settings || settingsWith(),
            formatTime: s => "t" + s
        });
        verify(o !== null);
        return o;
    }

    function flashes() {
        return fakeModel.calls.filter(c => c.op === "flash");
    }

    // KWin's signals one by one, then the settle step.
    function send(o, changes) {
        for (const c of changes)
            o.propertiesChanged(c);
        return o.settle();
    }

    function test_first_state_is_silent() {
        const o = make();
        o.propertiesChanged(dayState);
        verify(o.announced !== null);
        compare(o.settle(), "");
        compare(flashes().length, 0);
        // partial properties before GetAll are not enough to compare
        const p = make();
        p.propertiesChanged({ currentTemperature: 5000 });
        compare(p.announced, null);
    }

    function test_suspend_and_resume() {
        const o = make();
        o.propertiesChanged(dayState);
        // the applet's "Suspend": running goes first, inhibited follows
        send(o, [{ running: false }, { inhibited: true }]);
        compare(flashes().length, 1);
        compare(flashes()[0].props.title, "Night Light suspended");
        compare(flashes()[0].props.icon, "redshift-status-off");
        compare(flashes()[0].props.mergeKey, "eyot.nightlight");
        compare(flashes()[0].caller, "builtin:nightlight");
        send(o, [{ running: true }, { inhibited: false }]);
        compare(flashes()[1].props.title, "Night Light on");
        compare(flashes()[1].props.subtitle, "Warm colours from t" + evening);
    }

    function test_switched_on_at_night_is_one_flash() {
        const o = make();
        o.propertiesChanged(Object.assign({}, dayState, { enabled: false, running: false }));
        send(o, [{ enabled: true }, { running: true }, { daylight: false }, { targetTemperature: 4500 }]);
        compare(flashes().length, 1);
        compare(flashes()[0].props.title, "Night Light on");
        compare(flashes()[0].props.subtitle, "Warm colours · 4500 K");
        send(o, [{ enabled: false }, { running: false }, { daylight: true }]);
        compare(flashes()[1].props.title, "Night Light off");
    }

    function test_transitions() {
        const o = make();
        o.propertiesChanged(dayState);
        send(o, [{ daylight: false }, { previousTransitionDateTime: evening, previousTransitionDuration: 1800000 }]);
        compare(flashes().length, 1);
        compare(flashes()[0].props.title, "Night Light: evening");
        compare(flashes()[0].props.subtitle, "Warmer colours until t" + (evening + 1800));
        send(o, [{ daylight: true }, { previousTransitionDateTime: evening + 43200, previousTransitionDuration: 0 }]);
        compare(flashes()[1].props.title, "Night Light: morning");
        compare(flashes()[1].props.subtitle, "Day colours");
        compare(flashes()[1].props.icon, "redshift-status-day");
        // temperature steps during a transition are not news
        send(o, [{ currentTemperature: 6000 }, { currentTemperature: 5950 }]);
        compare(flashes().length, 2);
    }

    function test_transitions_can_be_turned_off() {
        const o = make(settingsWith(s => { s.sources.nightlight.transitions = false; }));
        o.propertiesChanged(dayState);
        send(o, [{ daylight: false }]);
        compare(flashes().length, 0);
        send(o, [{ running: false }, { inhibited: true }]);
        compare(flashes().length, 1);
    }

    function test_constant_mode_has_no_transitions() {
        const o = make();
        o.propertiesChanged(Object.assign({}, dayState, { mode: 0, daylight: false, targetTemperature: 4200 }));
        send(o, [{ daylight: true }]);
        compare(flashes().length, 0);
        send(o, [{ running: false }]);
        send(o, [{ running: true }]);
        compare(flashes()[1].props.subtitle, "Warm colours · 4200 K");
    }

    function test_kwin_restart_is_silent() {
        const o = make();
        o.propertiesChanged(dayState);
        o.lost();
        o.propertiesChanged(Object.assign({}, dayState, { running: false, enabled: false }));
        compare(o.settle(), "");
        compare(flashes().length, 0);
    }

    function test_settle_is_coalesced_by_the_timer() {
        const o = make();
        o.propertiesChanged(dayState);
        o.propertiesChanged({ running: false });
        o.propertiesChanged({ inhibited: true });
        verify(o.settleTimer.running);
        tryVerify(() => flashes().length === 1, 2000);
        verify(!o.settleTimer.running);
        compare(flashes()[0].props.title, "Night Light suspended");
    }

    function test_pure_settle() {
        const a = N.snapshot(dayState);
        compare(N.settle(null, a), null);
        compare(N.settle(a, N.snapshot(Object.assign({}, dayState, { running: false, enabled: false }))).type, "off");
        compare(N.settle(a, N.snapshot(Object.assign({}, dayState, { available: false, running: false }))), null);
        verify(!N.complete({ enabled: true }));
        verify(N.complete({ running: false }));
    }

    function test_schema_defaults() {
        const s = Schema.defaultSettings().sources.nightlight;
        compare(s.enabled, true);
        compare(s.transitions, true);
    }
}
