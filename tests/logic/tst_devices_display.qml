// SPDX-License-Identifier: GPL-3.0-or-later
//
// The display and sound-output sources without Qt's screens or an audio server: invented
// screen lists and outputs in (display.mjs, audiooutput.mjs), flashes out (DisplayCore,
// AudioOutputCore with a recording fake model).

import QtQuick
import QtTest

import "../../qml/sources/devices"
import "../../qml/sources/devices/display.mjs" as D
import "../../qml/sources/devices/audiooutput.mjs" as A
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "DevicesDisplayAudio"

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

    Component { id: displayComponent; DisplayCore {} }
    Component { id: audioComponent; AudioOutputCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function make(component, settings, extra) {
        fakeModel.calls = [];
        const o = createTemporaryObject(component, test, Object.assign({
            model: fakeModel, settings: settings || settingsWith()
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

    readonly property var laptop: ({ name: "eDP-1", manufacturer: "Acme Panels", model: "", serialNumber: "" })
    readonly property var monitor: ({ name: "HDMI-A-1", manufacturer: "Acme Inc.", model: "ACME View 27",
                                      serialNumber: "AV27-001" })
    readonly property var other: ({ name: "DP-2", manufacturer: "Example Corp", model: "EX 24",
                                    serialNumber: "EX-77" })

    // ---- display.mjs --------------------------------------------------------------------------

    function test_display_labels_and_internal() {
        verify(D.isInternal("eDP-1"));
        verify(D.isInternal("LVDS-1"));
        verify(D.isInternal("DSI-1"));
        verify(!D.isInternal("HDMI-A-1"));
        verify(!D.isInternal("DP-2"));
        compare(D.screenOf(test.monitor).label, "ACME View 27");
        compare(D.screenOf(test.laptop).label, "Acme Panels");
        compare(D.screenOf({ name: "Virtual-1" }).label, "Virtual-1");
    }

    function test_display_diff() {
        const a = D.snapshot([test.laptop]);
        const b = D.snapshot([test.laptop, test.monitor]);
        let r = D.diff(a, b, {});
        compare(r.added.length, 1);
        compare(r.added[0].name, "HDMI-A-1");
        compare(r.removed.length, 0);
        r = D.diff(b, a, {});
        compare(r.removed.length, 1);
        // The lid: built-in panels only with builtIn.
        r = D.diff(b, D.snapshot([test.monitor]), {});
        compare(r.removed.length, 0);
        r = D.diff(b, D.snapshot([test.monitor]), { builtIn: true });
        compare(r.removed.length, 1);
        // Another monitor on the same connector.
        const swapped = Object.assign({}, test.monitor, { serialNumber: "AV27-002" });
        r = D.diff(b, D.snapshot([test.laptop, swapped]), {});
        compare(r.added.length, 1);
        compare(r.removed.length, 1);
    }

    function test_display_core_baseline_and_changes() {
        const c = make(displayComponent);
        c.screensChanged([test.laptop, test.monitor]);
        compare(c.flush(), null);
        compare(flashes().length, 0);

        c.screensChanged([test.laptop]);
        verify(c.settleTimer.running);
        c.flush();
        let f = flashes();
        compare(f.length, 1);
        compare(f[0].caller, "builtin:display");
        compare(f[0].props.kind, "status");
        compare(f[0].props.mergeKey, "eyot.display");
        compare(f[0].props.icon, "video-display");
        compare(f[0].props.title, "ACME View 27 disconnected");
        compare(f[0].props.subtitle, "HDMI-A-1");

        c.screensChanged([test.laptop, test.monitor]);
        c.flush();
        f = flashes();
        compare(f.length, 2);
        compare(f[1].props.title, "ACME View 27 connected");
    }

    function test_display_core_quick_return_is_not_news() {
        const c = make(displayComponent);
        c.screensChanged([test.monitor]);
        c.screensChanged([]);
        c.screensChanged([test.monitor]);
        c.flush();
        compare(flashes().length, 0);
    }

    function test_display_core_several() {
        const c = make(displayComponent);
        c.screensChanged([test.laptop]);
        c.screensChanged([test.laptop, test.monitor, test.other]);
        c.flush();
        let f = flashes();
        compare(f[0].props.title, "2 displays connected");
        compare(f[0].props.subtitle, "EX 24, ACME View 27");       // in connector order
        c.screensChanged([test.laptop, test.other]);
        c.screensChanged([test.laptop, Object.assign({}, test.monitor, { name: "DP-3" })]);
        c.flush();
        f = flashes();
        compare(f[1].props.title, "Displays changed");
        // The monitor moved to another connector and the other one left.
        compare(f[1].props.subtitle, "+ ACME View 27 · − EX 24, ACME View 27");
    }

    function test_display_core_built_in_option() {
        const c = make(displayComponent, settingsWith(s => { s.sources.display.builtIn = true; }));
        c.screensChanged([test.laptop, test.monitor]);
        c.screensChanged([test.monitor]);
        c.flush();
        const f = flashes();
        compare(f.length, 1);
        compare(f[0].props.icon, "computer-laptop");
        compare(f[0].props.title, "Acme Panels disconnected");
        compare(f[0].props.subtitle, "eDP-1");
        const quiet = make(displayComponent);
        quiet.screensChanged([test.laptop, test.monitor]);
        quiet.screensChanged([test.monitor]);
        quiet.flush();
        compare(flashes().length, 0);
    }

    function test_display_core_settles_with_its_timer() {
        const c = make(displayComponent, null, { settleMs: 30 });
        c.screensChanged([test.laptop]);
        c.screensChanged([test.laptop, test.monitor]);
        compare(flashes().length, 0);
        tryCompare(c.settleTimer, "running", false, 1000);
        compare(flashes().length, 1);
    }

    // ---- audiooutput.mjs ----------------------------------------------------------------------

    readonly property var speakers: ({ name: "alsa_output.pci-0000_00_1f.3.analog-stereo", description: "Built-in Audio",
                                       formFactor: "internal", bus: "pci", api: "alsa", portName: "analog-output-speaker",
                                       portDescription: "Speakers", portType: "Speaker", portCount: 2, age: -1 })
    readonly property var buds: ({ name: "bluez_output.00_11_22_33_44_55.1", description: "Aurora Buds",
                                   formFactor: "headset", bus: "bluetooth", api: "bluez5", portName: "headset-output",
                                   portDescription: "Headset", portType: "Headset", portCount: 1, age: 1200 })
    readonly property var hdmi: ({ name: "alsa_output.pci-0000_01_00.1.hdmi-stereo", description: "Graphics HDMI Audio",
                                   formFactor: "", bus: "pci", api: "alsa", portName: "hdmi-output-0",
                                   portDescription: "HDMI / DisplayPort", portType: "HDMI", portCount: 1, age: -1 })

    function test_audio_should_show() {
        const opts = A.optionsOf({}, {});
        verify(!A.shouldShow(test.hdmi, "device", { sinceStart: 500, options: opts }));
        verify(A.shouldShow(test.hdmi, "device", { sinceStart: 5000, options: opts }));
        verify(A.shouldShow(test.speakers, "port", { sinceStart: 5000, options: opts }));
        verify(!A.shouldShow(test.speakers, "port", { sinceStart: 5000, options: A.optionsOf({ ports: false }, {}) }));
        // A Bluetooth output that just appeared: the Bluetooth source told already.
        verify(!A.shouldShow(test.buds, "device", { sinceStart: 9000, options: opts }));
        verify(A.shouldShow(test.buds, "device", { sinceStart: 9000, options: A.optionsOf({}, { enabled: false }) }));
        verify(A.shouldShow(test.buds, "device", { sinceStart: 9000, options: A.optionsOf({}, { connections: false }) }));
        verify(A.shouldShow(Object.assign({}, test.buds, { age: 60000 }), "device", { sinceStart: 90000, options: opts }));
        verify(A.shouldShow(Object.assign({}, test.buds, { age: -1 }), "device", { sinceStart: 90000, options: opts }));
        verify(!A.shouldShow({ name: "" }, "device", { sinceStart: 9000, options: opts }));
        verify(!A.shouldShow(test.hdmi, "other", { sinceStart: 9000, options: opts }));
    }

    function test_audio_icons_and_labels() {
        compare(A.iconOf(test.speakers), "audio-speakers");
        compare(A.iconOf(Object.assign({}, test.speakers, { portType: "Headphones" })), "audio-headphones");
        compare(A.iconOf(test.buds), "audio-headset");
        compare(A.iconOf(test.hdmi), "video-display");
        compare(A.iconOf({ formFactor: "headphone" }), "audio-headphones");
        compare(A.iconOf({ api: "bluez5" }), "audio-headphones");
        compare(A.iconOf({ bus: "usb" }), "audio-card");
        compare(A.iconOf({}), "audio-speakers");
        let l = A.labelsOf(test.speakers, "device");
        compare(l.title, "Speakers");
        compare(l.detail, "Built-in Audio");
        l = A.labelsOf(test.hdmi, "device");
        compare(l.title, "Graphics HDMI Audio");
        compare(l.detail, "");
        l = A.labelsOf(Object.assign({}, test.hdmi, { portCount: 1 }), "port");
        compare(l.title, "HDMI / DisplayPort");
    }

    function test_audio_core() {
        const c = make(audioComponent, null, { clock: () => test.fakeNow });
        compare(c.startedAt, test.fakeNow);
        verify(!c.outputChanged(test.hdmi, test.speakers, "device"));          // just started
        test.fakeNow += 3000;
        verify(c.outputChanged(test.hdmi, test.speakers, "device"));
        verify(c.outputChanged(Object.assign({}, test.speakers, { portDescription: "Headphones", portType: "Headphones" }),
                               test.speakers, "port"));
        const f = flashes();
        compare(f.length, 2);
        compare(f[0].caller, "builtin:audioOutput");
        compare(f[0].props.kind, "status");
        compare(f[0].props.mergeKey, "eyot.audioOutput");
        compare(f[0].props.icon, "video-display");
        compare(f[0].props.title, "Sound: Graphics HDMI Audio");
        compare(f[0].props.subtitle, "");
        compare(f[1].props.icon, "audio-headphones");
        compare(f[1].props.title, "Sound: Headphones");
        compare(f[1].props.subtitle, "Built-in Audio");
        verify(!c.outputChanged(test.buds, test.speakers, "device"));          // Bluetooth hand-over
    }

    function test_audio_core_ports_off() {
        const c = make(audioComponent, settingsWith(s => { s.sources.audioOutput.ports = false; }),
                       { clock: () => test.fakeNow });
        test.fakeNow += 3000;
        verify(!c.outputChanged(test.speakers, test.speakers, "port"));
        verify(c.outputChanged(test.hdmi, test.speakers, "device"));
    }
}
