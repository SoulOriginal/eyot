// SPDX-License-Identifier: GPL-3.0-or-later
//
// The network source without the bus (NetworkCore): invented NetworkManager readings in,
// model calls out (a recording fake model), the access point read, the settle timer, the
// "no internet" activity with its "Sign in" action, names hidden by setting, the environment.

import QtQuick
import QtTest

import "../../qml/sources/network"
import "../../qml/sources/network/network.mjs" as Net
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "NetworkSource"

    property real fakeNow: 5000000
    readonly property string pre: "/org/freedesktop/NetworkManager/ActiveConnection/"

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

    Component { id: coreComponent; NetworkCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    property var apReads: []

    function make(settings, withAccessPoints) {
        fakeModel.calls = [];
        test.apReads = [];
        const extra = { model: fakeModel, settings: settings || settingsWith(), clock: () => test.fakeNow };
        if (withAccessPoints !== false)
            extra.readAccessPoint = (path, ap) => { test.apReads = test.apReads.concat([[path, ap]]); };
        const o = createTemporaryObject(coreComponent, test, extra);
        verify(o !== null);
        return o;
    }

    function mgr(extra) {
        return Object.assign({
            State: 70, Connectivity: 4, NetworkingEnabled: true,
            WirelessEnabled: true, WirelessHardwareEnabled: true, WwanEnabled: true, WwanHardwareEnabled: true,
            RadioFlags: 1, ActiveConnections: [], PrimaryConnection: "/",
            ConnectivityCheckUri: "http://check.example.org/online.txt"
        }, extra || {});
    }

    function acProps(type, state, extra) {
        return Object.assign({ Id: "Connection", Uuid: "u-" + type, Type: type, State: state, StateFlags: 0,
                               Devices: ["/org/freedesktop/NetworkManager/Devices/3"], SpecificObject: "/" }, extra || {});
    }

    function wifiProps(state) {
        return acProps("802-11-wireless", state, { Id: "Harbour", Uuid: "u-harbour",
                                                   SpecificObject: "/org/freedesktop/NetworkManager/AccessPoint/12" });
    }

    function calls(op) {
        return fakeModel.calls.filter(c => c.op === op);
    }

    function advance(o, ms) {
        test.fakeNow += ms;
        o.tick();
    }

    function init() {
        fakeNow = 5000000;
    }

    function test_quiet_start_and_environment() {
        const o = make();
        const p = test.pre + "1";
        o.managerChanged(mgr({ ActiveConnections: [p], PrimaryConnection: p }));
        o.connectionChanged(p, acProps("802-3-ethernet", 2, { Id: "Wired connection 1" }));
        compare(fakeModel.calls.length, 0);
        compare(o.environment, { status: { network: { airplane: false, vpn: false, wifi: false, wired: true, limited: false } } });
        verify(!o.wake.running);
    }

    function test_wifi_connected_flash() {
        const o = make();
        const p = test.pre + "4";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [p] }));
        o.connectionChanged(p, wifiProps(1));
        compare(test.apReads, [[p, "/org/freedesktop/NetworkManager/AccessPoint/12"]]);
        o.connectionChanged(p, wifiProps(2));
        compare(calls("flash").length, 0);                         // waits for the access point
        // a reply for another access point is ignored
        o.accessPointRead(p, "/org/freedesktop/NetworkManager/AccessPoint/99", { Ssid: [65], Strength: 10 });
        compare(calls("flash").length, 0);
        o.accessPointRead(p, "/org/freedesktop/NetworkManager/AccessPoint/12",
                          { Ssid: [0xd0, 0x9f, 0xd0, 0xb8, 0xd1, 0x80, 0x73], Strength: 81 });
        const f = calls("flash");
        compare(f.length, 1);
        compare(f[0].caller, "builtin:network");
        compare(f[0].props.kind, "status");
        compare(f[0].props.mergeKey, "eyot.network.wifi");
        compare(f[0].props.leading, { type: "icon", value: "network-wireless-signal-excellent" });
        compare(f[0].props.title, "Connected to Пирs");
        compare(f[0].props.subtitle, "Wi-Fi · signal 81 %");
        compare(f[0].props.trailing, { type: "none" });
        // the access point is read once per connection
        o.connectionChanged(p, wifiProps(2));
        compare(test.apReads.length, 1);
    }

    function test_unreadable_access_point() {
        const o = make();
        const p = test.pre + "4";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [p] }));
        o.connectionChanged(p, wifiProps(2));
        o.accessPointRead(p, "/org/freedesktop/NetworkManager/AccessPoint/12", null);
        const f = calls("flash");
        compare(f.length, 1);
        compare(f[0].props.title, "Connected to Harbour");
        compare(f[0].props.subtitle, "Wi-Fi");
    }

    function test_without_access_point_reader() {
        const o = make(null, false);
        const p = test.pre + "4";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [p] }));
        o.connectionChanged(p, wifiProps(2));
        compare(calls("flash").length, 1);
        compare(calls("flash")[0].props.title, "Connected to Harbour");
    }

    function test_names_hidden() {
        const o = make(settingsWith(s => { s.sources.network.showNames = false; }));
        const p = test.pre + "4";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [p] }));
        o.connectionChanged(p, wifiProps(2));
        o.accessPointRead(p, "/org/freedesktop/NetworkManager/AccessPoint/12", { Ssid: [72, 105], Strength: 40 });
        compare(calls("flash")[0].props.title, "Wi-Fi connected");
        compare(calls("flash")[0].props.subtitle, "Wi-Fi · signal 40 %");
        const v = test.pre + "7";
        o.managerChanged(mgr({ ActiveConnections: [p, v] }));
        o.connectionChanged(v, acProps("vpn", 2, { Id: "Office" }));
        compare(calls("flash")[1].props.title, "VPN connected");
        compare(calls("flash")[1].props.subtitle, "");
    }

    function test_loss_waits_for_the_timer() {
        const o = make();
        const p = test.pre + "2";
        o.managerChanged(mgr({ ActiveConnections: [p] }));
        o.connectionChanged(p, acProps("802-3-ethernet", 2, { Id: "Wired connection 1" }));
        o.wiredChanged(p, { Carrier: true, Speed: 1000 });
        o.wiredChanged(p, { Carrier: false, Speed: 0 });
        verify(o.wake.running);
        compare(o.wake.interval, Net.LOSS_SETTLE);
        compare(calls("flash").length, 0);
        advance(o, Net.LOSS_SETTLE);
        verify(!o.wake.running);
        const f = calls("flash");
        compare(f.length, 1);
        compare(f[0].props.title, "Cable unplugged");
        compare(f[0].props.subtitle, "Wired connection 1");
        compare(f[0].props.leading.value, "network-wired-disconnected");
        compare(f[0].props.mergeKey, "eyot.network.wired");
        // the deactivation later says nothing more; the manager drops the connection
        o.connectionState(p, 4, Net.AC_REASON.deviceDisconnected);
        o.managerChanged(mgr());
        advance(o, Net.LOSS_SETTLE);
        compare(calls("flash").length, 1);
        compare(o.connections, {});
    }

    function test_wired_and_vpn_texts() {
        const o = make();
        const w = test.pre + "2";
        const v = test.pre + "7";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [w] }));
        o.connectionChanged(w, acProps("802-3-ethernet", 1, { Id: "Wired connection 1" }));
        o.wiredChanged(w, { Carrier: true, Speed: 2500 });
        o.connectionChanged(w, acProps("802-3-ethernet", 2, { Id: "Wired connection 1" }));
        compare(calls("flash")[0].props.title, "Ethernet connected");
        compare(calls("flash")[0].props.subtitle, "Wired connection 1 · 2.5 Gb/s");
        o.managerChanged(mgr({ ActiveConnections: [w, v] }));
        o.connectionChanged(v, acProps("vpn", 1, { Id: "Office" }));
        o.connectionState(v, 4, Net.AC_REASON.noSecrets);
        const f = calls("flash");
        compare(f.length, 2);
        compare(f[1].props.title, "VPN connection failed");
        compare(f[1].props.subtitle, "Office · A password or key is needed");
        compare(f[1].props.leading.value, "network-vpn");
    }

    function test_airplane_flash() {
        const o = make();
        o.managerChanged(mgr());
        o.managerChanged(mgr({ WirelessEnabled: false }));
        o.managerChanged(mgr({ WirelessEnabled: false, WwanEnabled: false }));
        advance(o, Net.RADIO_SETTLE);
        const f = calls("flash");
        compare(f.length, 1);
        compare(f[0].props.title, "Airplane mode on");
        compare(f[0].props.leading.value, "network-flightmode-on");
        compare(f[0].props.mergeKey, "eyot.network.radio");
        compare(o.environment.status.network.airplane, true);
    }

    function test_no_internet_activity_and_sign_in() {
        const o = make();
        const p = test.pre + "1";
        o.managerChanged(mgr({ ActiveConnections: [p], PrimaryConnection: p }));
        o.connectionChanged(p, acProps("802-3-ethernet", 2, { Id: "Wired connection 1" }));
        o.managerChanged(mgr({ ActiveConnections: [p], PrimaryConnection: p, State: 60, Connectivity: 3 }));
        compare(calls("show").length, 0);
        compare(o.wake.interval, Net.INTERNET_GRACE);
        advance(o, Net.INTERNET_GRACE);
        const s = calls("show");
        compare(s.length, 1);
        compare(s[0].props.id, "eyot.network.internet");
        compare(s[0].props.priority, "low");
        compare(s[0].props.title, "No internet");
        compare(s[0].props.subtitle, "Wired connection 1 · connected without internet access");
        compare(s[0].props.actions, undefined);
        // captive portal: updated in place with a Sign in button
        o.managerChanged(mgr({ ActiveConnections: [p], PrimaryConnection: p, State: 60, Connectivity: 2 }));
        const u = calls("update");
        compare(u.length, 1);
        compare(u[0].id, "eyot.network.internet");
        compare(u[0].props.title, "Sign in to the network");
        compare(u[0].props.actions, [{ id: "signin", label: "Sign in" }]);
        // back online: ended with success
        o.managerChanged(mgr({ ActiveConnections: [p], PrimaryConnection: p }));
        const e = calls("end");
        compare(e.length, 1);
        compare(e[0].options.status, "success");
        compare(e[0].options.final.title, "Connected to the internet");
    }

    function test_no_internet_dismissed_by_the_user() {
        const o = make();
        o.managerChanged(mgr({ State: 60, Connectivity: 3 }));
        compare(calls("show").length, 1);
        o.closed("eyot.network.internet", "dismissed");
        o.managerChanged(mgr({ State: 60, Connectivity: 2 }));
        advance(o, Net.INTERNET_GRACE);
        compare(calls("show").length, 1);
        compare(calls("update").length, 0);
        // our own end does not count as a dismissal
        o.managerChanged(mgr());
        o.managerChanged(mgr({ State: 60, Connectivity: 3 }));
        advance(o, Net.INTERNET_GRACE);
        compare(calls("show").length, 2);
        o.closed("eyot.network.internet", "ended");
        verify(o.state.internet.shown);
    }

    function test_no_internet_as_flash_and_off() {
        const o = make(settingsWith(s => { s.sources.network.noInternet = "flash"; }));
        o.managerChanged(mgr());
        o.managerChanged(mgr({ State: 60, Connectivity: 3 }));
        advance(o, Net.INTERNET_GRACE);
        compare(calls("show").length, 0);
        compare(calls("flash").length, 1);
        compare(calls("flash")[0].props.mergeKey, "eyot.network.internet");
        compare(calls("flash")[0].props.title, "No internet");
        // switched off while shown as an activity: ended
        const a = make();
        a.managerChanged(mgr({ State: 60, Connectivity: 3 }));
        compare(calls("show").length, 1);
        a.settings = settingsWith(s => { s.sources.network.noInternet = "off"; });
        compare(calls("end").length, 1);
        compare(calls("end")[0].options.dismissAfter, 0);
    }

    function test_manager_lost() {
        const o = make();
        o.managerChanged(mgr({ State: 60, Connectivity: 3 }));
        o.managerLost();
        compare(calls("end").length, 1);
        compare(o.environment, {});
        verify(!o.wake.running);
    }

    function test_settings_turn_events_off() {
        const o = make(settingsWith(s => { s.sources.network.airplane = false; s.sources.network.vpn = false; }));
        const v = test.pre + "7";
        o.managerChanged(mgr());
        o.managerChanged(mgr({ ActiveConnections: [v], WirelessEnabled: false, WwanEnabled: false }));
        o.connectionChanged(v, acProps("vpn", 2, { Id: "Office" }));
        advance(o, Net.RADIO_SETTLE);
        compare(fakeModel.calls.length, 0);
    }

    function test_paths_not_listed_are_ignored() {
        const o = make();
        o.managerChanged(mgr());
        o.connectionChanged(test.pre + "9", acProps("vpn", 2));
        o.connectionState(test.pre + "9", 2, 1);
        compare(o.connections, {});
        verify(!o.validPath("/"));
        verify(!o.validPath("relative/path"));
        verify(!o.validPath("/a//b"));
        verify(o.validPath("/org/freedesktop/NetworkManager/ActiveConnection/3"));
        compare(o.activePaths(), []);
        o.managerChanged(mgr({ ActiveConnections: ["/", "x", test.pre + "1", test.pre + "1"] }));
        compare(o.activePaths(), [test.pre + "1"]);
    }
}
