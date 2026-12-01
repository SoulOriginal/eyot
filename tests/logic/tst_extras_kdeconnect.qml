// SPDX-License-Identifier: GPL-3.0-or-later
//
// KDE Connect without the bus: kdeconnect.mjs parsing and battery rules, and
// KdeConnectCore with a recording fake model — calls with the daemon's call notification
// ("Mute"), missed calls, phone battery, "Find phone" and received files. Invented devices,
// names and numbers only.

import QtQuick
import QtTest

import "../../qml/sources/extras"
import "../../qml/sources/extras/kdeconnect.mjs" as K
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "ExtrasKdeConnect"

    property real fakeNow: 100000
    readonly property string phone: "a1b2c3d4_0000_4e5f_9a8b_0123456789ab"
    readonly property string tablet: "tab_7777"

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        property int flashes: 0
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) { record({ op: "show", id: props.id, props: props, caller: caller }); return props.id; }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-" + (++flashes); }
        function list(caller) { return []; }
    }

    Component { id: coreComponent; KdeConnectCore {} }

    SignalSpy { id: ringSpy; signalName: "ringRequested" }
    SignalSpy { id: muteSpy; signalName: "muteRequested" }
    SignalSpy { id: openSpy; signalName: "openRequested" }
    SignalSpy { id: showSpy; signalName: "showRequested" }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function files(target) {
        if (target.indexOf("missing") >= 0)
            return { ok: false };
        const name = target.substring(target.lastIndexOf("/") + 1);
        return { ok: true, path: target.replace("file://", ""), name: name, folder: "/srv/demo/Downloads",
                 icon: "application-pdf", openable: name.indexOf(".sh") < 0 };
    }

    function make(settings) {
        fakeModel.calls = [];
        fakeModel.flashes = 0;
        const o = createTemporaryObject(coreComponent, test, {
            model: fakeModel, settings: settings || settingsWith(), clock: () => test.fakeNow,
            inspectFile: t => test.files(t)
        });
        verify(o !== null);
        for (const spy of [ringSpy, muteSpy, openSpy, showSpy]) {
            spy.clear();
            spy.target = o;
        }
        return o;
    }

    function addPhone(o, extra) {
        o.deviceUpdated(phone, Object.assign({ name: "Pixel Test", type: "smartphone", iconName: "smartphone-symbolic",
                                               isReachable: true, isPaired: true }, extra || {}),
                        ["kdeconnect_telephony", "kdeconnect_battery", "kdeconnect_findmyphone", "kdeconnect_share",
                         "kdeconnect_ping"]);
    }

    function ops(op) {
        return fakeModel.calls.filter(c => c.op === op);
    }

    function init() {
        fakeNow = 100000;
    }

    // ---- kdeconnect.mjs ---------------------------------------------------------------------

    function test_paths() {
        compare(K.parsePath("/modules/kdeconnect/devices/" + phone + "/telephony"), { id: phone, plugin: "telephony" });
        compare(K.parsePath("/modules/kdeconnect/devices/" + phone), { id: phone, plugin: "" });
        compare(K.parsePath("/modules/kdeconnect/devices/../x/telephony"), null);
        compare(K.parsePath("/modules/kdeconnect/devices/a-b/battery"), null);
        compare(K.parsePath("/org/other/devices/x/battery"), null);
        verify(!K.validDeviceId("a/b"));
        verify(!K.validDeviceId(""));
        compare(K.devicePath(phone), "/modules/kdeconnect/devices/" + phone);
    }

    function test_device_and_plugins() {
        const d = K.readDevice({ name: "Pixel\n Test", type: "smartphone", iconName: "bad icon",
                                 isReachable: true, pairState: 3 });
        compare(d.name, "Pixel Test");
        compare(d.icon, "");
        verify(d.reachable);
        verify(d.paired);
        compare(K.readPlugins(["kdeconnect_battery", 7, "kdeconnect_share"]),
                { telephony: false, battery: true, findmyphone: false, share: true });
        compare(K.readPlugins(null).battery, false);
    }

    function test_calls_and_shares_are_parsed() {
        compare(K.readCall("callReceived", "+00 555 0100", "Alex Example"),
                { event: "ringing", who: "Alex Example", number: "+00 555 0100" });
        compare(K.readCall("missedCall", "+00 555 0100", "").who, "+00 555 0100");
        compare(K.readCall("talking", "1", "x"), null);
        compare(K.muteKey(["default", "Open", "1", "Mute Call"]), "1");
        compare(K.muteKey(["default", ""]), "");
        compare(K.readShare("file:///srv/demo/Downloads/a.pdf").kind, "file");
        compare(K.readShare("/tmp/kdeconnect-text.txt").target, "/tmp/kdeconnect-text.txt");
        compare(K.readShare("https://example.org/page"), null);
        compare(K.readShare(""), null);
    }

    function test_battery_rules() {
        let b = K.initialBattery();
        let r = K.battery(b, false, 64, { low: 15 });
        compare(r.events.length, 0);
        r = K.battery(r.battery, false, 15, { low: 15 });
        compare(r.events, [{ type: "low", level: 15 }]);
        r = K.battery(r.battery, false, 14, { low: 15 });            // once
        compare(r.events.length, 0);
        r = K.battery(r.battery, false, 16, { low: 15 });            // not re-armed yet (+2)
        r = K.battery(r.battery, false, 15, { low: 15 });
        compare(r.events.length, 0);
        r = K.battery(r.battery, true, 15, { low: 15 });             // charging re-arms
        r = K.battery(r.battery, false, 15, { low: 15 });
        compare(r.events.length, 1);
        // full once per charge, never on the first reading
        compare(K.battery(K.initialBattery(), true, 100).events.length, 0);
        r = K.battery(K.initialBattery(), true, 98);
        r = K.battery(r.battery, true, 100);
        compare(r.events, [{ type: "full", level: 100 }]);
        r = K.battery(r.battery, true, 100);
        compare(r.events.length, 0);
        r = K.battery(r.battery, false, 100);
        r = K.battery(r.battery, true, 100);
        compare(r.events.length, 1);
        // a first reading that is already low is reported once
        compare(K.battery(K.initialBattery(), false, 9, { low: 15 }).events[0].type, "low");
        // no battery
        compare(K.battery(K.initialBattery(), false, -1).events.length, 0);
    }

    // ---- calls ------------------------------------------------------------------------------

    function test_incoming_call_and_mute() {
        const o = make();
        addPhone(o);
        verify(o.tapWanted);
        const id = o.callReceived(phone, "callReceived", "+00 555 0100", "Alex Example");
        compare(id, "eyot.kdeconnect.call");
        const s = ops("show")[0];
        compare(s.caller, "builtin:kdeconnect");
        compare(s.props.kind, "call");
        compare(s.props.priority, "high");
        compare(s.props.alert, true);
        compare(s.props.title, "Alex Example");
        compare(s.props.subtitle, "Incoming call · Pixel Test");
        compare(s.props.timeout, K.RING_TIMEOUT_S);
        compare(s.props.actions.length, 0);                          // no mute before the notification
        // the daemon's call notification arrives: the button appears
        o.notificationShown(41, "callReceived", "Pixel Test", ["1", "Mute Call"]);
        const u = ops("update");
        compare(u.length, 1);
        compare(u[0].props.actions[0].id, "mute");
        // pressing it asks the tap to invoke the notification's button
        o.actionInvoked("eyot.kdeconnect.call", "mute");
        compare(muteSpy.count, 1);
        compare(muteSpy.signalArguments[0][0], 41);
        compare(muteSpy.signalArguments[0][1], "1");
        o.muteSent(true);
        const after = ops("update");
        compare(after[after.length - 1].props.actions[0].toggled, true);
        o.actionInvoked("eyot.kdeconnect.call", "mute");             // already muted
        compare(muteSpy.count, 1);
        // answered or hung up: the notification closes, the call goes
        o.notificationClosed(41);
        const e = ops("end");
        compare(e.length, 1);
        compare(e[0].id, "eyot.kdeconnect.call");
        compare(o.call, null);
    }

    function test_notification_before_the_signal() {
        const o = make();
        addPhone(o);
        o.notificationShown(7, "callReceived", "Pixel Test", ["1", "Mute Call"]);
        fakeNow += 300;
        o.callReceived(phone, "callReceived", "", "+00 555 0199");
        compare(ops("show")[0].props.actions[0].id, "mute");
        // too late: a notification older than 5 s is not bound
        const p = make();
        addPhone(p);
        p.notificationShown(8, "callReceived", "Pixel Test", ["1", "Mute Call"]);
        fakeNow += 6000;
        p.callReceived(phone, "callReceived", "", "+00 555 0199");
        compare(ops("show")[0].props.actions.length, 0);
    }

    function test_other_notifications_are_ignored() {
        const o = make();
        addPhone(o);
        o.callReceived(phone, "callReceived", "", "Sam Sample");
        o.notificationShown(5, "missedCall", "Pixel Test", ["1", "Mute Call"]);
        o.notificationShown(6, "callReceived", "Another Phone", ["1", "Mute Call"]);
        o.notificationShown(7, "callReceived", "Pixel Test", ["default", "Open"]);
        compare(ops("update").length, 0);
        o.notificationClosed(6);
        compare(ops("end").length, 0);
    }

    function test_missed_call() {
        const o = make();
        addPhone(o);
        o.callReceived(phone, "callReceived", "", "Sam Sample");
        o.callReceived(phone, "missedCall", "", "Sam Sample");
        const s = ops("show");
        compare(s.length, 2);
        compare(s[1].props.kind, "notification");
        compare(s[1].props.icon, "call-missed");
        compare(s[1].props.subtitle, "Missed call · Pixel Test");
        compare(s[1].props.timeout, 600);
        compare(s[1].props.actions[0].id, "find");
        verify(s[1].props.alert !== true);
        // Find phone from the missed call
        o.actionInvoked("eyot.kdeconnect.call", "find");
        compare(ringSpy.count, 1);
        compare(ringSpy.signalArguments[0][0], phone);
        // a late close of the ringing notification does not end the missed call
        o.notificationClosed(99);
        compare(ops("end").length, 0);
    }

    function test_missed_calls_can_be_left_out() {
        const o = make(settingsWith(s => { s.sources.kdeconnect.missedCallFor = 0; }));
        addPhone(o);
        o.callReceived(phone, "callReceived", "", "Sam Sample");
        o.callReceived(phone, "missedCall", "", "Sam Sample");
        compare(ops("show").length, 1);
        compare(ops("end").length, 1);
    }

    function test_calls_switch() {
        const o = make(settingsWith(s => { s.sources.kdeconnect.calls = false; }));
        addPhone(o);
        verify(!o.tapWanted);
        compare(o.callReceived(phone, "callReceived", "", "Sam Sample"), "");
        compare(fakeModel.calls.length, 0);
        const p = make(settingsWith(s => { s.sources.kdeconnect.muteButton = false; }));
        addPhone(p);
        verify(!p.tapWanted);
    }

    function test_tap_follows_reachable_telephony() {
        const o = make();
        verify(!o.tapWanted);
        addPhone(o);
        verify(o.tapWanted);
        o.deviceGone(phone);
        verify(!o.tapWanted);
        o.deviceUpdated(phone, { name: "Pixel Test", type: "smartphone", isReachable: true, isPaired: true },
                        ["kdeconnect_battery"]);
        verify(!o.tapWanted);
        o.deviceUpdated(phone, { name: "Pixel Test", type: "smartphone", isReachable: true, isPaired: false },
                        ["kdeconnect_telephony"]);
        verify(!o.tapWanted);                                        // not paired
    }

    function test_service_lost_ends_a_ringing_call() {
        const o = make();
        addPhone(o);
        o.callReceived(phone, "callReceived", "", "Sam Sample");
        o.serviceLost();
        compare(ops("end").length, 1);
        verify(!o.devices[phone].reachable);
        verify(!o.tapWanted);
    }

    // ---- battery ----------------------------------------------------------------------------

    function test_phone_battery_flashes() {
        const o = make();
        addPhone(o);
        o.batteryChanged(phone, false, 40);
        o.batteryChanged(phone, false, 15);
        let f = ops("flash");
        compare(f.length, 1);
        compare(f[0].props.title, "Phone battery low · 15 %");
        compare(f[0].props.subtitle, "Pixel Test");
        compare(f[0].props.leading.type, "ring");
        compare(f[0].props.leading.value, 0.15);
        compare(f[0].props.expandable, true);
        compare(f[0].props.actions[0].id, "find");
        // Find phone from the flash's card
        o.actionInvoked("eyot.t-1", "find");
        compare(ringSpy.count, 1);
        o.closed("eyot.t-1", "expired");
        o.actionInvoked("eyot.t-1", "find");
        compare(ringSpy.count, 1);
        // charged
        o.batteryChanged(phone, true, 99);
        o.batteryChanged(phone, true, 100);
        f = ops("flash");
        compare(f.length, 2);
        compare(f[1].props.title, "Phone charged");
        // a tablet says so
        o.deviceUpdated(tablet, { name: "Slate", type: "tablet", isReachable: true, isPaired: true }, []);
        o.batteryChanged(tablet, false, 5);
        f = ops("flash");
        compare(f[2].props.title, "Tablet battery low · 5 %");
        compare(f[2].props.expandable, false);                       // no findmyphone plugin
    }

    function test_battery_settings() {
        const o = make(settingsWith(s => { s.sources.kdeconnect.lowBattery = 30; s.sources.kdeconnect.findPhone = false; }));
        addPhone(o);
        o.batteryChanged(phone, false, 40);
        o.batteryChanged(phone, false, 29);
        const f = ops("flash");
        compare(f.length, 1);
        compare(f[0].props.actions.length, 0);
        const p = make(settingsWith(s => { s.sources.kdeconnect.battery = false; }));
        addPhone(p);
        p.batteryChanged(phone, false, 3);
        compare(fakeModel.calls.length, 0);
    }

    function test_unknown_devices_are_ignored() {
        const o = make();
        compare(o.batteryChanged("nobody", false, 3).length, 0);
        compare(o.callReceived("bad/id", "callReceived", "", "x"), "");
        compare(fakeModel.calls.length, 0);
    }

    // ---- find phone -------------------------------------------------------------------------

    function test_ring_and_result() {
        const o = make();
        addPhone(o);
        verify(o.ring(phone));
        compare(ringSpy.count, 1);
        o.ringResult(phone, true);
        o.ringResult(phone, false);
        const f = ops("flash");
        compare(f[0].props.title, "Ringing Pixel Test");
        compare(f[1].props.title, "Could not reach Pixel Test");
        o.deviceGone(phone);
        verify(!o.ring(phone));
        verify(!o.ring("nobody"));
    }

    // ---- files ------------------------------------------------------------------------------

    function test_received_files() {
        const o = make();
        addPhone(o);
        compare(o.shareReceived(phone, "file:///srv/demo/Downloads/report.pdf"), "eyot.kdeconnect.file");
        let s = ops("show");
        compare(s[0].props.title, "report.pdf");
        compare(s[0].props.subtitle, "Received from Pixel Test");
        compare(s[0].props.icon, "application-pdf");
        compare(s[0].props.defaultAction, "open");
        compare(s[0].props.actions.map(a => a.id), ["open", "show"]);
        compare(s[0].props.timeout, K.FILE_TIMEOUT_S);
        // a second file joins
        o.shareReceived(phone, "file:///srv/demo/Downloads/photo.jpg");
        s = ops("show");
        compare(s[1].props.title, "2 files received");
        compare(s[1].props.subtitle, "Last: photo.jpg · from Pixel Test");
        // Open opens the last one and ends the activity
        o.actionInvoked("eyot.kdeconnect.file", "open");
        compare(openSpy.count, 1);
        compare(openSpy.signalArguments[0][0], "/srv/demo/Downloads/photo.jpg");
        compare(ops("end").length, 1);
        compare(o.file, null);
    }

    function test_scripts_are_only_shown_in_their_folder() {
        const o = make();
        addPhone(o);
        o.shareReceived(phone, "file:///srv/demo/Downloads/run.sh");
        const s = ops("show")[0];
        compare(s.props.actions.map(a => a.id), ["show"]);
        compare(s.props.defaultAction, "show");
        o.actionInvoked("eyot.kdeconnect.file", "open");
        compare(openSpy.count, 0);
        o.actionInvoked("eyot.kdeconnect.file", "show");
        compare(showSpy.count, 1);
    }

    function test_links_and_missing_files_are_not_shown() {
        const o = make();
        addPhone(o);
        compare(o.shareReceived(phone, "https://example.org/x"), "");
        compare(o.shareReceived(phone, "file:///srv/demo/missing.txt"), "");
        compare(fakeModel.calls.length, 0);
        const p = make(settingsWith(s => { s.sources.kdeconnect.files = false; }));
        addPhone(p);
        compare(p.shareReceived(phone, "file:///srv/demo/Downloads/report.pdf"), "");
    }

    function test_schema_defaults() {
        const s = Schema.defaultSettings().sources.kdeconnect;
        compare(s.enabled, true);
        compare(s.calls, true);
        compare(s.muteButton, true);
        compare(s.missedCallFor, 600);
        compare(s.battery, true);
        compare(s.lowBattery, 15);
        compare(s.files, true);
        compare(s.findPhone, true);
    }
}
