// SPDX-License-Identifier: GPL-3.0-or-later
//
// Battery and charging rules over invented UPower DisplayDevice readings:
// plug and unplug, fully charged once per cycle, thresholds 20/10/5 with re-arming, the
// ongoing low-battery activity and the status cluster item. Never one event per percent.

import QtQuick
import QtTest

import "../../qml/sources/system/battery.mjs" as B

TestCase {
    name: "SystemBattery"

    readonly property var opts: ({ thresholds: [20, 10, 5], chargeEvents: true })

    function dev(level, state, extra) {
        return Object.assign({ IsPresent: true, Type: 2, Percentage: level, State: state,
                               TimeToEmpty: 0, TimeToFull: 0 }, extra || {});
    }

    // Feeds readings in order; returns {state, events (all), last}.
    function run(readings, options) {
        let s = B.initialState();
        const all = [];
        let last = null;
        for (const r of readings) {
            last = B.update(s, r, options || opts);
            s = last.state;
            for (const e of last.events) all.push(e);
        }
        return { state: s, events: all, last: last };
    }

    function types(events) {
        return events.map(e => e.type);
    }

    function test_thresholds_are_sorted_and_limited() {
        compare(B.thresholdsOf({ thresholds: [5, 20, 10] }), [20, 10, 5]);
        compare(B.thresholdsOf({ thresholds: [30, 30, 0, 100, 15] }), [30, 15]);
        compare(B.thresholdsOf({}), [20, 10, 5]);
    }

    function test_no_battery_is_quiet() {
        const r = run([{ IsPresent: false, Type: 0, Percentage: 0, State: 0 }]);
        compare(r.events.length, 0);
        compare(r.last.status, null);
    }

    function test_first_reading_reports_nothing_above_thresholds() {
        const r = run([dev(64, B.STATE.discharging)]);
        compare(r.events.length, 0);
        compare(r.last.status.show, true);
        compare(r.last.status.level, 0.64);
        compare(r.last.status.charging, false);
    }

    function test_first_reading_below_second_threshold_starts_the_warning() {
        const r = run([dev(8, B.STATE.discharging)]);
        compare(types(r.events), ["lowActivity"]);
        compare(r.events[0].critical, false);
        compare(r.events[0].alert, false);
        const c = run([dev(3, B.STATE.discharging)]);
        compare(c.events[0].critical, true);
        // but no flash for a threshold that was crossed before start-up
        const f = run([dev(15, B.STATE.discharging), dev(14, B.STATE.discharging)]);
        compare(f.events.length, 0);
    }

    function test_plug_and_unplug() {
        const r = run([dev(50, B.STATE.discharging),
                       dev(50, B.STATE.charging, { TimeToFull: 4500 }),
                       dev(52, B.STATE.discharging, { TimeToEmpty: 7200 })]);
        compare(types(r.events), ["plug", "plug"]);
        compare(r.events[0].plugged, true);
        compare(r.events[0].charging, true);
        compare(r.events[0].seconds, 4500);
        compare(r.events[1].plugged, false);
        compare(r.events[1].seconds, 7200);
    }

    function test_on_battery_environment() {
        verify(!B.onBattery(B.initialState()));
        verify(B.onBattery(run([dev(50, B.STATE.discharging)]).state));
        verify(!B.onBattery(run([dev(50, B.STATE.discharging), dev(50, B.STATE.charging)]).state));
        verify(!B.onBattery(run([dev(80, B.STATE.pendingCharge)]).state));
        verify(!B.onBattery(null));
    }

    function test_pending_charge_counts_as_plugged() {
        const r = run([dev(80, B.STATE.discharging), dev(80, B.STATE.pendingCharge)]);
        compare(types(r.events), ["plug"]);
        compare(r.events[0].plugged, true);
        compare(r.events[0].charging, false);
    }

    function test_unknown_state_is_ignored() {
        const r = run([dev(50, B.STATE.discharging), dev(50, B.STATE.unknown), dev(50, B.STATE.discharging)]);
        compare(r.events.length, 0);
    }

    function test_charge_events_can_be_turned_off() {
        const o = { thresholds: [20, 10, 5], chargeEvents: false };
        const r = run([dev(50, B.STATE.discharging), dev(50, B.STATE.charging),
                       dev(100, B.STATE.fullyCharged)], o);
        compare(r.events.length, 0);
    }

    function test_full_once_per_cycle() {
        const r = run([dev(97, B.STATE.charging), dev(99, B.STATE.charging),
                       dev(100, B.STATE.fullyCharged), dev(100, B.STATE.fullyCharged),
                       dev(100, B.STATE.charging), dev(100, B.STATE.fullyCharged)]);
        compare(types(r.events), ["full"]);
        // a new cycle after unplugging
        const c = run([dev(100, B.STATE.fullyCharged), dev(99, B.STATE.discharging),
                       dev(99, B.STATE.charging), dev(100, B.STATE.fullyCharged)]);
        compare(types(c.events), ["plug", "plug", "full"]);
    }

    function test_started_full_reports_nothing() {
        compare(run([dev(100, B.STATE.fullyCharged)]).events.length, 0);
    }

    function test_thresholds_while_discharging() {
        const readings = [];
        for (let l = 25; l >= 2; --l)
            readings.push(dev(l, B.STATE.discharging));
        const r = run(readings);
        // flash at 20, then the warning at 10 escalating at 5; level updates in between
        compare(r.events[0].type, "low");
        compare(r.events[0].level, 19);
        compare(r.events[0].threshold, 20);
        const starts = r.events.filter(e => e.type === "lowActivity");
        compare(starts[0].level, 9);
        compare(starts[0].critical, false);
        const escalation = starts.filter(e => e.alert);
        compare(escalation.length, 1);
        compare(escalation[0].level, 4);
        compare(escalation[0].critical, true);
        // never a flash per percent: exactly one "low"
        compare(r.events.filter(e => e.type === "low").length, 1);
    }

    function test_level_updates_of_the_warning_are_in_place() {
        const r = run([dev(12, B.STATE.discharging), dev(9, B.STATE.discharging),
                       dev(8, B.STATE.discharging), dev(8, B.STATE.discharging)]);
        const lows = r.events.filter(e => e.type === "lowActivity");
        compare(lows.length, 2);              // start at 9, update at 8, nothing for the same 8
        compare(lows[1].level, 8);
        compare(lows[1].alert, false);
    }

    function test_big_drop_goes_straight_to_critical() {
        const r = run([dev(30, B.STATE.discharging), dev(4, B.STATE.discharging)]);
        compare(types(r.events), ["lowActivity"]);
        compare(r.events[0].critical, true);
        compare(r.events[0].alert, true);
    }

    function test_charging_ends_the_warning_and_rearms() {
        const r = run([dev(9, B.STATE.discharging), dev(9, B.STATE.charging),
                       dev(9, B.STATE.discharging), dev(8, B.STATE.discharging)]);
        // unplugging below 10 % warns again at once; the next percent only updates it
        compare(types(r.events), ["lowActivity", "plug", "lowEnd", "plug", "lowActivity", "lowActivity"]);
        compare(r.events[4].level, 9);
        compare(r.events[5].level, 8);
    }

    function test_rearm_needs_two_points() {
        // jitter around 20 % does not repeat the flash
        const j = run([dev(21, B.STATE.discharging), dev(19, B.STATE.discharging),
                       dev(21, B.STATE.discharging), dev(19, B.STATE.discharging)]);
        compare(j.events.filter(e => e.type === "low").length, 1);
        const r = run([dev(21, B.STATE.discharging), dev(19, B.STATE.discharging),
                       dev(22, B.STATE.discharging), dev(19, B.STATE.discharging)]);
        compare(r.events.filter(e => e.type === "low").length, 2);
    }

    function test_battery_removed_ends_the_warning() {
        const r = run([dev(7, B.STATE.discharging), { IsPresent: false, Percentage: 0, State: 0 }]);
        compare(types(r.events), ["lowActivity", "lowEnd"]);
        compare(r.last.status, null);
    }

    function test_status_cluster_item() {
        compare(run([dev(80, B.STATE.discharging)]).last.status.show, true);       // on battery
        compare(run([dev(80, B.STATE.fullyCharged)]).last.status.show, false);     // plugged, full
        compare(run([dev(80, B.STATE.pendingCharge)]).last.status.show, false);    // plugged, held
        const c = run([dev(80, B.STATE.charging)]).last.status;
        compare(c.show, true);
        compare(c.charging, true);
        compare(run([dev(25, B.STATE.pendingCharge)]).last.status.show, true);     // below 30 %
    }

    function test_ups_is_not_a_laptop_battery() {
        compare(run([dev(50, B.STATE.discharging, { Type: 3 })]).last.status, null);
    }

    function test_format_duration() {
        compare(B.formatDuration(0), "");
        compare(B.formatDuration(30), "1 min");
        compare(B.formatDuration(42 * 60), "42 min");
        compare(B.formatDuration(65 * 60), "1 h 05 min");
        compare(B.formatDuration(3 * 3600 + 20 * 60, { hm: "%1:%2", m: "%1m" }), "3:20");
    }
}
