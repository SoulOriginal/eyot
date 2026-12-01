// SPDX-License-Identifier: GPL-3.0-or-later
//
// System health without the probe: health.mjs and HealthCore with a recording fake
// model, fed with invented disk and sensor readings.

import QtQuick
import QtTest

import "../../qml/sources/extras"
import "../../qml/sources/extras/health.mjs" as H
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "ExtrasHealth"

    readonly property real gib: H.GIB

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) { record({ op: "show", id: props.id, props: props, caller: caller }); return props.id; }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-1"; }
        function list(caller) { return []; }
    }

    Component { id: coreComponent; HealthCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        s.sources.health.enabled = true;
        if (fn)
            fn(s);
        return s;
    }

    function make(settings) {
        fakeModel.calls = [];
        const o = createTemporaryObject(coreComponent, test, {
            model: fakeModel, settings: settings || settingsWith(),
            formatSize: b => (b / test.gib).toFixed(1) + " GiB"
        });
        verify(o !== null);
        return o;
    }

    function ops(op) {
        return fakeModel.calls.filter(c => c.op === op);
    }

    function disk(mount, sizeGiB, availGiB) {
        return { mount: mount, source: "/dev/test", fstype: "ext4", size: sizeGiB * gib, avail: availGiB * gib };
    }

    function sensor(id, chip, celsius, critical, label) {
        return { id: id, chip: chip, label: label || "", celsius: celsius, critical: critical || 0 };
    }

    // ---- health.mjs: disks ------------------------------------------------------------------

    function test_disk_rule_needs_both_limits() {
        const l = H.limitsOf({});
        compare(l, { diskPercent: 5, diskGiB: 5, tempLimit: 95 });
        verify(H.diskLow(disk("/", 40, 1.9), l, false));             // 4.75 % and < 5 GiB
        verify(!H.diskLow(disk("/", 40, 2.1), l, false));            // 5.25 %
        verify(!H.diskLow(disk("/data", 2000, 60), l, false));       // 3 % but 60 GiB left
        verify(H.diskLow(disk("/data", 2000, 4), l, false));
        verify(!H.diskLow({ mount: "/", size: 0, avail: 0 }, l, false));
        // hysteresis: low until one point and one GiB more
        verify(H.diskLow(disk("/", 40, 2.1), l, true));
        verify(!H.diskLow(disk("/", 40, 2.5), l, true));             // 6.25 %
    }

    function test_disks_reducer() {
        let r = H.disks(H.initialState(), [disk("/home", 100, 3), disk("/", 40, 1), disk("/big", 4000, 100)], {});
        compare(r.low.map(d => d.mount), ["/", "/home"]);
        verify(r.added);
        r = H.disks(r.state, [disk("/home", 100, 2.5), disk("/", 40, 1)], {});
        verify(!r.added);
        r = H.disks(r.state, [disk("/home", 100, 9), disk("/", 40, 1)], {});
        compare(r.low.map(d => d.mount), ["/"]);
        r = H.disks(r.state, [], {});
        compare(r.low.length, 0);
        // the limits come from the options and are clamped
        compare(H.limitsOf({ diskPercent: 90, diskGiB: 0, tempLimit: 300 }), { diskPercent: 50, diskGiB: 0.5, tempLimit: 120 });
    }

    // ---- health.mjs: temperatures -----------------------------------------------------------

    function test_temperature_limits() {
        compare(H.limitOf(sensor("a", "coretemp", 50, 100), 95), 95);
        compare(H.limitOf(sensor("b", "nvme", 50, 84.85), 95), 79.85);
        compare(H.limitOf(sensor("c", "k10temp", 50, 0), 90), 90);
        compare(H.category("coretemp"), "cpu");
        compare(H.category("amdgpu"), "gpu");
        compare(H.category("nvme"), "ssd");
        compare(H.category("spd5118"), "memory");
        compare(H.category("acpitz"), "");
    }

    function test_heat_needs_two_readings_and_cools_with_hysteresis() {
        let r = H.temperatures(H.initialState(), [sensor("cpu", "coretemp", 97, 100)], {});
        compare(r.hot, null);                                        // one spike
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 96, 100)], {});
        compare(r.hot.id, "cpu");
        verify(r.started);
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 91, 100)], {});
        verify(r.hot !== null);                                      // within 5 °C: still hot
        verify(!r.started);
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 89, 100)], {});
        compare(r.hot, null);
        verify(r.ended);
        // a reading below the limit in between starts over
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 96, 100)], {});
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 80, 100)], {});
        r = H.temperatures(r.state, [sensor("cpu", "coretemp", 96, 100)], {});
        compare(r.hot, null);
    }

    function test_hottest_sensor_wins() {
        let s = H.initialState();
        const read = [sensor("cpu", "coretemp", 96, 100), sensor("ssd", "nvme", 84, 84.85, "Composite")];
        let r = H.temperatures(s, read, {});
        r = H.temperatures(r.state, read, {});
        compare(r.hot.id, "ssd");                                    // 4.15 over vs 1 over
        // a sensor that disappears is no longer hot
        r = H.temperatures(r.state, [], {});
        verify(r.ended);
    }

    // ---- HealthCore -------------------------------------------------------------------------

    function test_low_disk_activity() {
        const o = make();
        o.disksChecked([disk("/", 40, 1.5), disk("/home", 400, 300)]);
        let s = ops("show");
        compare(s.length, 1);
        compare(s[0].id, "eyot.health.disk");
        compare(s[0].caller, "builtin:health");
        compare(s[0].props.alert, true);
        compare(s[0].props.title, "Low disk space");
        compare(s[0].props.subtitle, "/ · 1.5 GiB free");
        compare(s[0].props.body, "/: 1.5 GiB free of 40.0 GiB");
        // same disk, less space: updated in place, no new alert
        o.disksChecked([disk("/", 40, 1.2)]);
        compare(ops("show").length, 1);
        compare(ops("update")[0].props.subtitle, "/ · 1.2 GiB free");
        // a second disk gets low: shown again with an alert
        o.disksChecked([disk("/", 40, 1.2), disk("/var", 20, 0.5)]);
        s = ops("show");
        compare(s.length, 2);
        compare(s[1].props.subtitle, "2 disks almost full");
        compare(s[1].props.alert, true);
        // space freed: the activity ends
        o.disksChecked([disk("/", 40, 10), disk("/var", 20, 10)]);
        compare(ops("end").length, 1);
        verify(!o.diskShown);
    }

    function test_dismissed_disk_warning_waits_for_news() {
        const o = make();
        o.disksChecked([disk("/", 40, 1.5)]);
        o.closed("eyot.health.disk", "dismissed");
        o.disksChecked([disk("/", 40, 1.0)]);
        compare(ops("show").length, 1);
        compare(ops("update").length, 0);
        o.disksChecked([disk("/", 40, 1.0), disk("/var", 20, 0.5)]);
        compare(ops("show").length, 2);
    }

    function test_thresholds_apply_to_the_last_readings() {
        const o = make();
        o.disksChecked([disk("/", 40, 10)]);                         // 25 %: fine
        compare(ops("show").length, 0);
        const s = settingsWith(x => { x.sources.health.diskPercent = 50; x.sources.health.diskGiB = 100; });
        o.settings = s;
        tryVerify(() => ops("show").length === 1, 1000);
    }

    function test_overheating_activity() {
        const o = make();
        o.temperaturesChecked([sensor("cpu", "coretemp", 97, 100, "Package id 0")]);
        compare(ops("show").length, 0);
        o.temperaturesChecked([sensor("cpu", "coretemp", 98, 100, "Package id 0")]);
        const s = ops("show");
        compare(s.length, 1);
        compare(s[0].id, "eyot.health.heat");
        compare(s[0].props.priority, "high");
        compare(s[0].props.alert, true);
        compare(s[0].props.title, "Overheating");
        compare(s[0].props.subtitle, "CPU · 98 °C");
        o.temperaturesChecked([sensor("cpu", "coretemp", 99, 100, "Package id 0")]);
        compare(ops("update")[0].props.subtitle, "CPU · 99 °C");
        o.temperaturesChecked([sensor("cpu", "coretemp", 70, 100, "Package id 0")]);
        const e = ops("end");
        compare(e.length, 1);
        compare(e[0].options.status, "success");
        compare(e[0].options.final.subtitle, "Cooled down");
    }

    function test_unknown_chip_is_named_by_its_label() {
        const o = make(settingsWith(x => { x.sources.health.tempLimit = 60; }));
        o.temperaturesChecked([sensor("z", "acpitz", 70, 0, "")]);
        o.temperaturesChecked([sensor("z", "acpitz", 71, 0, "")]);
        compare(ops("show")[0].props.subtitle, "acpitz · 71 °C");
    }

    function test_checks_can_be_turned_off() {
        const o = make(settingsWith(x => { x.sources.health.disk = false; x.sources.health.temperature = false; }));
        o.disksChecked([disk("/", 40, 0.1)]);
        o.temperaturesChecked([sensor("cpu", "coretemp", 110, 0)]);
        o.temperaturesChecked([sensor("cpu", "coretemp", 110, 0)]);
        compare(fakeModel.calls.length, 0);
        // turning a check off ends its activity
        const p = make();
        p.disksChecked([disk("/", 40, 0.1)]);
        p.settings = settingsWith(x => { x.sources.health.disk = false; });
        compare(ops("end").length, 1);
    }

    function test_schema_defaults() {
        const s = Schema.defaultSettings().sources.health;
        compare(s.enabled, false);
        compare(s.disk, true);
        compare(s.diskPercent, 5);
        compare(s.diskGiB, 5);
        compare(s.temperature, true);
        compare(s.tempLimit, 95);
    }
}
