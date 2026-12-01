// SPDX-License-Identifier: GPL-3.0-or-later
//
// The pill-only mode (settings presentation.mode "pill"): nothing opens
// beside the pill. No card (click, hover, alert, idle click), no detached circles (the queue is
// a count), HUDs as a level inside the pill over an activity, flashes as a short change of the
// pill's content, and the actions of an activity that asks for an answer stay reachable as
// buttons inside the pill and in the menu. The default mode is unchanged.

import QtQuick
import QtTest

import "../../qml/logic/engine.mjs" as E
import "../../qml/logic/presenter.mjs" as P
import "fixtures.mjs" as F

TestCase {
    name: "PillMode"

    readonly property real t0: F.T0
    property var log: []

    function init() {
        log = [];
    }
    function at(dt) {
        return t0 + (dt || 0);
    }
    function pill(patch) {
        return F.world({ settingsPatch: Object.assign({ presentation: { mode: "pill" } }, patch || {}) });
    }
    function show(w, props, caller, dt) {
        return F.step(E.apiShow(w, props, caller || F.ALICE, at(dt)), log);
    }
    function end(w, id, caller, dt) {
        return F.step(E.apiEnd(w, id, { dismissAfter: 0 }, caller || F.ALICE, at(dt)), log);
    }
    function flash(w, props, caller, dt) {
        return F.step(E.apiFlash(w, props, caller || F.ALICE, at(dt)), log);
    }
    function user(w, ev, dt) {
        return F.step(E.user(w, ev, at(dt)), log);
    }
    function tick(w, dt) {
        return F.step(E.tick(w, at(dt)), log);
    }
    function st(w, dt) {
        return E.apiState(w, at(dt));
    }
    function pres(w, dt) {
        return E.present(w, at(dt), F.measure);
    }
    function actions() {
        return log.filter(e => e.type === "action").map(e => e.id + ":" + e.actionId);
    }
    function question(extra) {
        return Object.assign({ id: "usb", kind: "notification", priority: "high", title: "New USB device",
                               sticky: true,
                               actions: [{ id: "allow", label: "Allow" }, { id: "block", label: "Block", style: "destructive" }] },
                             extra || {});
    }
    readonly property var volume: ({ kind: "hud", mergeKey: "eyot.osd.volume", icon: "audio-volume-medium",
                                     progress: 0.4, title: "40" })

    function test_default_is_full() {
        let w = F.world();
        compare(w.settings.presentation.mode, "full");
        w = show(w, { id: "a", title: "A" });
        w = user(w, { type: "click", button: "left", target: "pill", id: "a" });
        compare(st(w).view, "expanded", "the full mode still opens the card");
        compare(pres(w).mode, "full");
        compare(pres(w).queueCount, 0);
        compare(pres(w).primary.inline.length, 0);
        compare(E.capabilities(w).features.length, 0);
    }

    function test_no_card_from_click_hover_middle_or_idle() {
        let w = F.world({ preset: "three-part", settingsPatch: { presentation: { mode: "pill" } } });
        w = user(w, { type: "click", button: "left", target: "pill", id: "" });
        compare(st(w).view, "idle", "an idle click opens nothing");
        w = show(w, { id: "a", title: "A" });
        w = user(w, { type: "click", button: "left", target: "pill", id: "a" }, 10);
        compare(st(w, 10).view, "compact");
        compare(st(w, 10).expanded, false);
        w = user(w, { type: "click", button: "middle", target: "pill", id: "a" }, 20);
        compare(st(w, 20).view, "compact", "middle click");
        w = user(w, { type: "hover", target: "pill", id: "a" }, 30);
        compare(P.peekDue(w, at(1000)), 0, "no peek is ever due");
        w = tick(w, 1000);
        compare(st(w, 1000).view, "compact", "hover opens nothing");
        w = user(w, { type: "activate", id: "a" }, 1100);
        compare(st(w, 1100).expanded, false, "the debug click opens nothing either");
    }

    function test_default_action_still_runs() {
        let w = show(pill(), { id: "a", title: "A", defaultAction: "open", actions: [{ id: "open", label: "Open" }] });
        w = user(w, { type: "click", button: "left", target: "pill", id: "a" });
        compare(actions().join(","), "a:open");
    }

    function test_queue_is_a_count_not_circles() {
        let w = show(pill({ queue: { maxCircles: 2 } }), { id: "a", title: "A", priority: "high" });
        w = show(w, { id: "b", title: "B" }, F.BOB, 10);
        w = show(w, { id: "c", title: "C" }, F.CAROL, 20);
        const s = st(w, 30);
        compare(s.view, "compact", "never minimal");
        compare(s.secondary.length, 0);
        const p = pres(w, 30);
        compare(p.circles.length, 0);
        compare(p.secondaries.length, 0);
        compare(p.queueCount, 2);
        // the count shows the next activity
        w = user(w, { type: "click", button: "left", target: "pill", id: "a", zone: "count" }, 100);
        compare(st(w, 100).primary, "b");
        w = user(w, { type: "click", button: "left", target: "pill", id: "b", zone: "count" }, 300);
        compare(st(w, 300).primary, "c");
    }

    function test_hud_is_a_level_inside_the_pill() {
        let w = show(pill(), { id: "a", title: "A" });
        w = flash(w, volume, F.OSD, 10);
        compare(st(w, 10).view, "compact", "the HUD does not take the pill from the activity");
        const p = pres(w, 10);
        verify(p.hudInPlace !== null, "the level is drawn inside the pill");
        compare(p.hudInPlace.progress, 0.4);
        compare(p.transient, null);
        compare(p.circles.length, 0);
        // without an activity the HUD is the pill itself, still without circles
        // a HUD with only text (a layout) takes the pill for a moment instead
        let text = show(pill(), { id: "a", title: "A" });
        text = flash(text, { kind: "hud", mergeKey: "eyot.osd.layout", icon: "keyboard-layout", title: "English (US)" },
                     F.OSD, 10);
        compare(st(text, 10).view, "hud");
        compare(pres(text, 10).hudInPlace, null);
        compare(pres(text, 10).circles.length, 0);
        let idle = flash(pill(), volume, F.OSD);
        compare(st(idle).view, "hud");
        compare(pres(idle).circles.length, 0);
        compare(pres(idle).hudInPlace, null);
    }

    function test_flash_changes_the_pill_and_gives_it_back() {
        let w = show(pill(), { id: "a", title: "A" });
        w = flash(w, { title: "Copied" }, F.BOB, 100);
        compare(st(w, 100).view, "hud");
        const p = pres(w, 100);
        compare(p.transient.title, "Copied");
        compare(p.secondaries.length, 0, "the activity does not move into a circle (only the full mode does that)");
        compare(p.circles.length, 0);
        w = tick(w, 2700);
        compare(st(w, 2700).view, "compact");
        compare(st(w, 2700).primary, "a");
        // a click on the flash ends it, an expandable one too (no card to open)
        w = flash(w, { title: "More", expandable: true }, F.BOB, 3000);
        w = user(w, { type: "click", button: "left", target: "pill", id: "" }, 3100);
        compare(st(w, 3100).view, "compact");
    }

    function test_alert_takes_the_pill_instead_of_a_card() {
        let w = show(pill(), { id: "a", title: "A", priority: "high" });
        w = flash(w, { title: "Copied" }, F.BOB, 10);
        compare(st(w, 10).view, "hud");
        w = show(w, question({ priority: "normal", sticky: false, alert: true }), F.CAROL, 20);
        const s = st(w, 20);
        compare(s.expanded, false, "no alert card");
        compare(s.view, "compact", "the flash shown meanwhile gives way");
        compare(s.primary, "usb", "the alerting activity is in the pill at once");
        compare(pres(w, 20).expandMode, "");
        // it holds the pill for timeouts.alert, then the flash comes back for its remaining time
        w = tick(w, 2000);
        compare(st(w, 2000).view, "compact");
        w = tick(w, 20 + 4000);
        compare(st(w, 4020).view, "hud", "the flash resumes after the hold");
        compare(pres(w, 4020).transient.title, "Copied");
    }

    function test_actions_inside_the_pill_and_in_the_menu() {
        let w = show(pill(), { id: "copy", title: "Copying", progress: 0.4, actions: [{ id: "stop", label: "Stop" }] });
        compare(pres(w).primary.inline.length, 0, "a normal activity keeps its actions in the menu");
        w = show(w, question(), F.BOB, 10);
        const p = pres(w, 10);
        compare(p.primary.id, "usb");
        compare(p.primary.inline.map(a => a.id).join(","), "allow,block");
        // a button inside the pill answers the client
        w = user(w, { type: "action", id: "usb", actionId: "allow" }, 20);
        compare(actions().join(","), "usb:allow");
        // the menu lists them as well, and the next activity
        w = user(w, { type: "rightClick", target: "pill", id: "usb" }, 30);
        const items = pres(w, 30).menu.items;
        compare(items.map(i => i.id + (i.actionId ? ":" + i.actionId : "")).join(","),
                "dismiss,action:allow,action:block,dismissAll,next,pause,settings");
        w = user(w, { type: "menu", item: "action", id: "usb", actionId: "block" }, 40);
        compare(actions().join(","), "usb:allow,usb:block");
        w = user(w, { type: "rightClick", target: "pill", id: "usb" }, 50);
        w = user(w, { type: "menu", item: "next" }, 60);
        compare(st(w, 60).primary, "copy");
        // an action the activity did not declare is not sent
        w = user(w, { type: "menu", item: "action", id: "usb", actionId: "format" }, 70);
        compare(actions().length, 2);
    }

    function test_inline_actions_rule() {
        const c = a => P.inlineActions(a, { actions: a.actions || [] });
        compare(c({ kind: "generic", priority: "critical", actions: [{ id: "x" }] }).length, 1);
        compare(c({ kind: "generic", priority: "high", actions: [{ id: "x" }] }).length, 1);
        compare(c({ kind: "generic", priority: "normal", sticky: true, actions: [{ id: "x" }] }).length, 1);
        compare(c({ kind: "generic", priority: "normal", actions: [{ id: "x" }] }).length, 0);
        compare(c({ kind: "media", priority: "critical", actions: [{ id: "x" }] }).length, 0);
        compare(c({ kind: "timer", priority: "high", hostTimer: {}, actions: [{ id: "x" }] }).length, 0);
        compare(c({ kind: "generic", priority: "high", transient: true, actions: [{ id: "x" }] }).length, 0);
        compare(c({ kind: "generic", priority: "high", state: "ended", actions: [{ id: "x" }] }).length, 0);
    }

    function test_critical_call_answerable_in_the_pill() {
        let w = show(pill(), { id: "media", kind: "media", title: "Song" }, F.MEDIA);
        w = show(w, { id: "call", kind: "call", priority: "critical", title: "Incoming call", alert: true,
                      actions: [{ id: "decline", label: "Decline" }, { id: "answer", label: "Answer" }] }, F.BOB, 10);
        compare(st(w, 10).primary, "call");
        compare(st(w, 10).expanded, false);
        compare(pres(w, 10).primary.inline.length, 2);
        compare(pres(w, 10).queueCount, 1);
        w = flash(w, volume, F.OSD, 20);
        compare(st(w, 20).view, "compact", "the call keeps the pill under a volume change");
    }

    function test_switching_to_pill_closes_an_open_card() {
        let w = show(F.world(), { id: "a", title: "A" });
        w = show(w, { id: "b", title: "B" }, F.BOB, 5);
        w = user(w, { type: "click", button: "left", target: "pill", id: "a" }, 10);
        compare(st(w, 10).view, "expanded");
        w = F.step(E.setSettings(w, F.settings({ presentation: { mode: "pill" } }), at(20)), log);
        compare(st(w, 20).view, "compact");
        compare(st(w, 20).expanded, false);
        compare(st(w, 20).secondary.length, 0);
        // and back: the circles return, no card is left over
        w = F.step(E.setSettings(w, F.settings(), at(30)), log);
        compare(st(w, 30).view, "minimal");
    }

    function test_capability() {
        compare(E.capabilities(pill()).features.join(","), "pill-only");
        compare(E.capabilities().features.length, 0);
    }
}
