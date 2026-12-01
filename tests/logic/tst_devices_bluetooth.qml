// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Bluetooth source without the bus: invented BlueZ objects in (bluetooth.mjs), model calls out
// (BluetoothCore with a recording fake model).

import QtQuick
import QtTest

import "../../qml/sources/devices"
import "../../qml/sources/devices/bluetooth.mjs" as B
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "DevicesBluetooth"

    readonly property string adapter: "/org/bluez/hci0"
    readonly property string buds: "/org/bluez/hci0/dev_00_11_22_33_44_55"
    readonly property string mouse: "/org/bluez/hci0/dev_00_11_22_33_44_66"

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        property int next: 0
        // mergeKey → id, as the model keeps the id of a merged transient.
        property var byMergeKey: ({})
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) { record({ op: "show", props: props, caller: caller }); return props.id; }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) {
            let id = props.mergeKey ? byMergeKey[props.mergeKey] : undefined;
            if (!id) {
                id = "eyot.t-" + (++next);
                if (props.mergeKey) {
                    const m = Object.assign({}, byMergeKey);
                    m[props.mergeKey] = id;
                    byMergeKey = m;
                }
            }
            record({ op: "flash", id: id, props: props, caller: caller });
            return id;
        }
        function list(caller) { return []; }
    }

    Component { id: coreComponent; BluetoothCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function make(settings) {
        fakeModel.calls = [];
        fakeModel.byMergeKey = ({});
        const o = createTemporaryObject(coreComponent, test, { model: fakeModel, settings: settings || settingsWith() });
        verify(o !== null);
        return o;
    }

    function flashes() {
        return fakeModel.calls.filter(c => c.op === "flash");
    }

    function device(props) {
        return Object.assign({ Address: "00:11:22:33:44:55", Alias: "Aurora Buds", Name: "AURORA-BT",
                               Icon: "audio-headset", Adapter: test.adapter, Paired: true, Trusted: true,
                               Connected: false, Blocked: false }, props || {});
    }

    function objects(extra) {
        const o = {};
        o[test.adapter] = { "org.bluez.Adapter1": { Powered: true, PowerState: "on", Alias: "laptop" } };
        o[test.buds] = { "org.bluez.Device1": device() };
        o[test.mouse] = { "org.bluez.Device1": device({ Address: "00:11:22:33:44:66", Alias: "Trail Mouse",
                                                         Icon: "input-mouse" }) };
        return Object.assign(o, extra || {});
    }

    // ---- bluetooth.mjs ----------------------------------------------------------------------

    function test_options() {
        compare(B.optionsOf({}).lowBattery, 20);
        compare(B.optionsOf({ lowBattery: 0 }).lowBattery, 0);
        compare(B.optionsOf({ lowBattery: "x" }).lowBattery, 20);
        compare(B.optionsOf({ connections: false }).connections, false);
    }

    function test_changes_before_the_first_set_wait() {
        const s = B.initialState();
        const r = B.propertiesChanged(s, test.buds, B.DEVICE, { Connected: true }, [], B.optionsOf({}));
        compare(r.events.length, 0);
        verify(!r.state.known);
    }

    function test_reset_is_silent() {
        const o = objects();
        o[test.buds]["org.bluez.Device1"].Connected = true;
        o[test.buds]["org.bluez.Battery1"] = { Percentage: 10 };
        const r = B.reset(o, B.optionsOf({}));
        compare(r.events.length, 0);
        verify(r.state.known);
        compare(B.connectedDevices(r.state).length, 1);
        compare(r.state.devices[test.buds].battery, 10);
        // Already low at start: no warning until it is armed again.
        verify(!r.state.devices[test.buds].lowArmed);
    }

    function test_connect_and_disconnect() {
        const opts = B.optionsOf({});
        let r = B.reset(objects(), opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "connected");
        compare(r.events[0].name, "Aurora Buds");
        compare(r.events[0].icon, "audio-headset");
        compare(r.events[0].battery, -1);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { RSSI: -40 }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: false }, [], opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "disconnected");
    }

    function test_unknown_or_blocked_devices_are_not_news() {
        const opts = B.optionsOf({});
        const o = objects();
        o[test.mouse]["org.bluez.Device1"].Paired = false;
        o[test.mouse]["org.bluez.Device1"].Trusted = false;
        o[test.buds]["org.bluez.Device1"].Blocked = true;
        let r = B.reset(o, opts);
        r = B.propertiesChanged(r.state, test.mouse, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events.length, 0);
        // Pairing completes while connected: now it counts.
        r = B.propertiesChanged(r.state, test.mouse, B.DEVICE, { Paired: true }, [], opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "connected");
        compare(r.events[0].name, "Trail Mouse");
    }

    function test_new_device_object_connected() {
        const opts = B.optionsOf({});
        let r = B.reset(objects(), opts);
        const path = "/org/bluez/hci0/dev_00_11_22_33_44_77";
        const ifaces = { "org.bluez.Device1": device({ Address: "00:11:22:33:44:77", Alias: "", Name: "Pad",
                                                       Icon: "bad icon!", Connected: true }),
                         "org.bluez.Battery1": { Percentage: 12 } };
        r = B.interfacesAdded(r.state, path, ifaces, opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "connected");
        compare(r.events[0].name, "Pad");
        compare(r.events[0].icon, B.FALLBACK_ICON);
        compare(r.events[0].battery, 12);
        verify(r.events[0].low);
        // Forgotten: the object goes, silently; later signals for it are ignored.
        r = B.interfacesRemoved(r.state, path, ["org.bluez.Device1", "org.bluez.Battery1"]);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, path, B.DEVICE, { Connected: false }, [], opts);
        compare(r.events.length, 0);
    }

    function test_adapter_switching_off_hides_disconnections() {
        const opts = B.optionsOf({});
        let r = B.reset(objects(), opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        r = B.propertiesChanged(r.state, test.mouse, B.DEVICE, { Connected: true }, [], opts);
        r = B.propertiesChanged(r.state, test.adapter, B.ADAPTER, { PowerState: "on-disabling" }, [], opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: false }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.adapter, B.ADAPTER, { Powered: false, PowerState: "off" }, [], opts);
        r = B.propertiesChanged(r.state, test.mouse, B.DEVICE, { Connected: false }, [], opts);
        compare(r.events.length, 0);
        // Back on: devices that reconnect are news again.
        r = B.propertiesChanged(r.state, test.adapter, B.ADAPTER, { Powered: true, PowerState: "on" }, [], opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "connected");
    }

    function test_battery_known_after_connecting() {
        const opts = B.optionsOf({});
        let r = B.reset(objects(), opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        r = B.interfacesAdded(r.state, test.buds, { "org.bluez.Battery1": { Percentage: 80 } }, opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "battery");
        compare(r.events[0].battery, 80);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 79 }, [], opts);
        compare(r.events.length, 0);
        r = B.interfacesRemoved(r.state, test.buds, ["org.bluez.Battery1"]);
        compare(r.state.devices[test.buds].battery, -1);
    }

    function test_low_battery_once_and_rearm() {
        const opts = B.optionsOf({ lowBattery: 20 });
        const o = objects();
        o[test.buds]["org.bluez.Device1"].Connected = true;
        o[test.buds]["org.bluez.Battery1"] = { Percentage: 30 };
        let r = B.reset(o, opts);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 21 }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 19 }, [], opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "lowBattery");
        compare(r.events[0].battery, 19);
        compare(r.events[0].threshold, 20);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 15 }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 24 }, [], opts);   // not 5 above
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 18 }, [], opts);
        compare(r.events.length, 0);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 25 }, [], opts);   // re-armed
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 19 }, [], opts);
        compare(r.events.length, 1);
        // A new connection re-arms it too.
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: false }, [], opts);
        r = B.propertiesChanged(r.state, test.buds, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events[0].type, "connected");
        verify(r.events[0].low);
        verify(!r.state.devices[test.buds].lowArmed);
    }

    function test_low_battery_off_and_connections_off() {
        let opts = B.optionsOf({ lowBattery: 0 });
        const o = objects();
        o[test.buds]["org.bluez.Device1"].Connected = true;
        o[test.buds]["org.bluez.Battery1"] = { Percentage: 50 };
        let r = B.reset(o, opts);
        r = B.propertiesChanged(r.state, test.buds, B.BATTERY, { Percentage: 3 }, [], opts);
        compare(r.events.length, 0);

        opts = B.optionsOf({ connections: false, lowBattery: 20 });
        r = B.reset(objects(), opts);
        r = B.interfacesAdded(r.state, test.buds, { "org.bluez.Device1": device({ Connected: true }),
                                                    "org.bluez.Battery1": { Percentage: 9 } }, opts);
        compare(r.events.length, 1);
        compare(r.events[0].type, "lowBattery");
        r = B.propertiesChanged(r.state, test.mouse, B.DEVICE, { Connected: true }, [], opts);
        compare(r.events.length, 0);
    }

    // ---- BluetoothCore ------------------------------------------------------------------------

    function test_core_connect_flash_and_battery_in_place() {
        const c = make();
        c.reset(objects());
        c.changed(test.buds, B.DEVICE, { Connected: true }, []);
        let f = flashes();
        compare(f.length, 1);
        compare(f[0].caller, "builtin:bluetooth");
        compare(f[0].props.kind, "status");
        compare(f[0].props.title, "Aurora Buds connected");
        compare(f[0].props.subtitle, "");
        compare(f[0].props.icon, "audio-headset");
        compare(f[0].props.mergeKey, "eyot.bluetooth.connection");
        // The level arrives a moment later: the same pop-up gets it.
        c.added(test.buds, { "org.bluez.Battery1": { Percentage: 80 } });
        f = flashes();
        compare(f.length, 2);
        compare(f[1].id, f[0].id);
        compare(f[1].props.title, "Aurora Buds connected · 80 %");
        compare(f[1].props.subtitle, "Battery 80 %");
        compare(f[1].props.trailing.type, "ring");
        compare(f[1].props.trailing.value, 0.8);
        // After the pop-up left, a later level is not shown.
        c.closed(f[0].id, "expired");
        c.changed(test.buds, B.BATTERY, { Percentage: 70 }, []);
        compare(flashes().length, 2);
    }

    function test_core_connections_close_together_share_a_popup() {
        const c = make();
        c.reset(objects());
        c.changed(test.buds, B.DEVICE, { Connected: true }, []);
        c.changed(test.mouse, B.DEVICE, { Connected: true }, []);
        let f = flashes();
        compare(f.length, 2);
        compare(f[1].props.title, "Aurora Buds, Trail Mouse connected");
        compare(f[1].props.icon, B.FALLBACK_ICON);
        // A battery level of one of several does not change the shared pop-up.
        c.added(test.buds, { "org.bluez.Battery1": { Percentage: 80 } });
        compare(flashes().length, 2);
        // A disconnection replaces it.
        c.changed(test.mouse, B.DEVICE, { Connected: false }, []);
        f = flashes();
        compare(f.length, 3);
        compare(f[2].props.title, "Trail Mouse disconnected");
        compare(f[2].props.trailing.type, "none");
    }

    function test_core_low_battery_flash() {
        const c = make(settingsWith(s => { s.sources.bluetooth.lowBattery = 25; }));
        const o = objects();
        o[test.buds]["org.bluez.Device1"].Connected = true;
        o[test.buds]["org.bluez.Battery1"] = { Percentage: 40 };
        c.reset(o);
        c.changed(test.buds, B.BATTERY, { Percentage: 24 }, []);
        const f = flashes();
        compare(f.length, 1);
        compare(f[0].props.mergeKey, "eyot.bluetooth.battery");
        compare(f[0].props.title, "Aurora Buds battery low · 24 %");
        compare(f[0].props.subtitle, "Below 25 %");
        compare(f[0].props.priority, "normal");
    }

    function test_core_connected_low_says_so() {
        const c = make();
        c.reset(objects());
        c.added(test.buds, { "org.bluez.Device1": device({ Connected: true }), "org.bluez.Battery1": { Percentage: 7 } });
        const f = flashes();
        compare(f.length, 1);
        compare(f[0].props.title, "Aurora Buds connected · battery low, 7 %");
    }

    function test_core_battery_and_low_in_one_change() {
        const c = make();
        c.reset(objects());
        c.changed(test.buds, B.DEVICE, { Connected: true }, []);
        c.added(test.buds, { "org.bluez.Battery1": { Percentage: 5 } });
        const f = flashes();
        compare(f.length, 2);
        compare(f[1].props.mergeKey, "eyot.bluetooth.battery");
        verify(c.connectionFlash === null);
    }

    function test_core_priority_override_and_off() {
        const c = make(settingsWith(s => { s.priorities.sources = { bluetooth: "high" }; }));
        c.reset(objects());
        c.changed(test.buds, B.DEVICE, { Connected: true }, []);
        compare(flashes()[0].props.priority, "high");
        const off = make(settingsWith(s => { s.sources.bluetooth.connections = false; }));
        off.reset(objects());
        off.changed(test.buds, B.DEVICE, { Connected: true }, []);
        compare(flashes().length, 0);
    }
}
