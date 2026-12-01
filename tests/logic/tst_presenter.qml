// SPDX-License-Identifier: GPL-3.0-or-later
//
// Views, transitions and input as event sequences through the engine.

import QtQuick
import QtTest

import "../../qml/logic/engine.mjs" as E
import "../../qml/logic/presenter.mjs" as P
import "../../qml/logic/deadlines.mjs" as D
import "../../qml/logic/layout.mjs" as L
import "fixtures.mjs" as F

TestCase {
    name: "Presenter"

    readonly property real t0: F.T0
    property var log: []

    function init() {
        log = [];
    }

    function at(dt) {
        return t0 + (dt || 0);
    }

    function show(w, props, caller, dt) {
        return F.step(E.apiShow(w, props, caller || F.ALICE, at(dt)), log);
    }

    function update(w, id, props, caller, dt) {
        return F.step(E.apiUpdate(w, id, props, caller || F.ALICE, at(dt)), log);
    }

    function end(w, id, opts, caller, dt) {
        return F.step(E.apiEnd(w, id, opts || {}, caller || F.ALICE, at(dt)), log);
    }

    function flash(w, props, caller, dt) {
        const r = E.apiFlash(w, props, caller || F.ALICE, at(dt));
        F.step(r, log);
        return r;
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

    function effects(type) {
        return log.filter(function (e) { return e.type === type; });
    }

    // ---- compact, minimal, idle and hidden ----------------------------------------------
    function test_V1_idle_compact_minimal() {
        let w = F.world();
        compare(st(w).view, "idle");
        w = show(w, { id: "a", title: "A" });
        compare(st(w).view, "compact");
        compare(st(w).primary, "a");
        w = show(w, { id: "b", title: "B" }, F.BOB, 10);
        compare(st(w, 10).view, "minimal");
        compare(st(w, 10).secondary.join(","), "b");
        w = end(w, "b", {}, F.BOB, 20);
        compare(st(w, 20).view, "compact");
        w = end(w, "a", {}, F.ALICE, 30);
        compare(st(w, 30).view, "idle");
        compare(st(w, 30).count, 0);
    }

    function test_V1_hidden_by_pause_and_fullscreen() {
        let w = show(F.world(), { id: "a" });
        w = user(w, { type: "menu", item: "pause" }, 100);
        compare(st(w, 200).view, "hidden");
        compare(st(w, 200).paused, true);
        compare(pres(w, 200).main.visible, false);
        w = show(w, { id: "crit", priority: "critical" }, F.BOB, 300);
        compare(st(w, 400).view, "compact");                  // critical is shown while paused
        compare(st(w, 400).primary, "crit");
        w = tick(w, 100 + P.PAUSE_MS);
        compare(st(w, 100 + P.PAUSE_MS).paused, false);
        // Fullscreen: an idle island is hidden; calls are shown over it.
        let f = F.step(E.setEnvironment(F.world(), { fullscreen: true }, at()));
        compare(st(f).view, "hidden");
        f = show(f, { id: "n" });
        compare(st(f).view, "hidden");
        f = show(f, { id: "call", kind: "call" }, F.BOB);
        compare(st(f).view, "compact");
        compare(st(f).primary, "call");
    }

    // ---- circles and the return to compact ----------------------------------------------
    function test_T5_T6_hud_over_primary() {
        let w = show(F.world(), { id: "a", title: "A" });
        const r = flash(w, { title: "Copied" }, F.BOB, 100);
        w = r.world;
        compare(st(w, 100).view, "hud");
        compare(st(w, 100).primary, "a");                     // still primary under the transient
        compare(st(w, 100).secondary.join(","), "a");         // The primary moves into the circle
        compare(pres(w, 100).transient.title, "Copied");
        compare(pres(w, 100).secondaries[0].id, "a");
        w = tick(w, 2600);
        compare(st(w, 2600).view, "compact");
        compare(effects("closed")[0].reason, "expired");
    }

    function test_Q9_circles_beyond_max_hidden() {
        let w = show(F.world(), { id: "a" });
        w = show(w, { id: "b" }, F.ALICE, 10);
        w = flash(w, { title: "x" }, F.BOB, 20).world;
        compare(st(w, 20).secondary.join(","), "a");          // maxCircles 1: b is hidden
        let w2 = F.world({ settingsPatch: { queue: { maxCircles: 2 } } });
        w2 = show(w2, { id: "a" });
        w2 = show(w2, { id: "b" }, F.ALICE, 10);
        w2 = show(w2, { id: "c" }, F.ALICE, 15);
        w2 = flash(w2, { title: "x" }, F.BOB, 20).world;
        compare(st(w2, 20).secondary.join(","), "a,b");
        const p = pres(w2, 20);
        compare(p.circles[0].side, "right");
        compare(p.circles[1].side, "left");
        verify(p.circles[0].offset > 0 && p.circles[1].offset < 0);
    }

    // ---- peek, hover and click ----------------------------------------------------------
    function test_T7_I1_hover_opens_peek_after_delay() {
        let w = show(F.world(), { id: "a", title: "A" });
        w = user(w, { type: "hover", target: "pill" }, 1000);
        compare(D.nextDeadline(w, at(1000)), at(1400));
        w = tick(w, 1399);
        compare(st(w, 1399).view, "compact");
        w = tick(w, 1400);
        compare(st(w, 1400).view, "expanded");
        compare(pres(w, 1400).expandMode, "peek");
        compare(st(w, 1400).pinned, false);
        compare(pres(w, 1400).card.id, "a");
        // Moving between shapes restarts the delay only for a new target.
        let w2 = show(F.world(), { id: "a" });
        w2 = user(w2, { type: "hover", target: "pill" }, 0);
        w2 = user(w2, { type: "hover", target: "pill" }, 300);
        w2 = tick(w2, 400);
        compare(st(w2, 400).view, "expanded");
    }

    function test_I1_hover_expands_off() {
        let w = show(F.world({ settingsPatch: { mouse: { hoverExpands: false } } }), { id: "a" });
        w = user(w, { type: "hover", target: "pill" }, 0);
        compare(D.nextDeadline(w, at(0)) === at(400), false);
        w = tick(w, 5000);
        compare(st(w, 5000).view, "compact");
    }

    function test_T8_I2_leave_grace() {
        let w = show(F.world(), { id: "a" });
        w = user(w, { type: "hover", target: "pill" }, 0);
        w = tick(w, 400);
        w = user(w, { type: "hover", target: "card", id: "a" }, 500);
        w = user(w, { type: "leave" }, 1000);
        compare(D.nextDeadline(w, at(1000)), at(1160));
        w = tick(w, 1159);
        compare(st(w, 1159).view, "expanded");
        // Coming back within the grace keeps the peek.
        let back = user(w, { type: "hover", target: "card", id: "a" }, 1100);
        back = tick(back, 2000);
        compare(st(back, 2000).view, "expanded");
        w = tick(w, 1160);
        compare(st(w, 1160).view, "compact");
        // A click outside never closes a peek.
        let p = show(F.world(), { id: "a" });
        p = user(p, { type: "hover", target: "pill" }, 0);
        p = tick(p, 400);
        p = user(p, { type: "click", button: "left", target: "outside" }, 500);
        compare(st(p, 500).view, "expanded");
    }

    function test_Q16_peek_of_circle_does_not_change_primary() {
        let w = show(F.world(), { id: "a" });
        w = show(w, { id: "b" }, F.BOB, 10);
        w = user(w, { type: "hover", target: "circle", id: "b" }, 100);
        w = tick(w, 500);
        compare(st(w, 500).view, "expanded");
        compare(pres(w, 500).card.id, "b");
        compare(st(w, 500).primary, "a");
        w = user(w, { type: "leave" }, 600);
        w = tick(w, 800);
        compare(st(w, 800).view, "minimal");
        compare(st(w, 800).primary, "a");
    }

    // ---- pinned cards and keyboard focus ------------------------------------------------
    function test_T9_T10_click_pins_and_collapses() {
        let w = show(F.world(), { id: "a", title: "A" });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        compare(st(w, 100).pinned, true);
        compare(pres(w, 100).keyboard, "onDemand");
        w = user(w, { type: "click", button: "left", target: "card" }, 200);
        compare(st(w, 200).view, "compact");
        compare(pres(w, 200).keyboard, "none");
        w = user(w, { type: "click", button: "middle", target: "pill" }, 300);
        compare(st(w, 300).pinned, true);
        w = user(w, { type: "click", button: "middle", target: "card" }, 400);
        compare(st(w, 400).view, "compact");
        w = user(w, { type: "click", button: "left", target: "pill" }, 500);
        w = user(w, { type: "key", key: "Escape" }, 600);
        compare(st(w, 600).view, "compact");
        w = user(w, { type: "click", button: "left", target: "pill" }, 700);
        w = user(w, { type: "focusOut" }, 800);
        compare(st(w, 800).view, "compact");
        w = user(w, { type: "click", button: "left", target: "pill" }, 900);
        w = user(w, { type: "click", button: "left", target: "outside" }, 1000);
        compare(st(w, 1000).view, "compact");
        // From a peek a click pins without closing.
        w = user(w, { type: "hover", target: "pill" }, 2000);
        w = tick(w, 2400);
        w = user(w, { type: "click", button: "left", target: "card" }, 2500);
        compare(st(w, 2500).pinned, true);
        // A pinned card stays when the pointer leaves.
        w = user(w, { type: "leave" }, 2600);
        w = tick(w, 5000);
        compare(st(w, 5000).pinned, true);
    }

    function test_defaultAction_and_clickOpensCard() {
        let w = show(F.world(), { id: "a", defaultAction: "open", token: F.TOKEN });
        w = update(w, "a", { token: F.TOKEN }, F.BOB, 10);
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        const a = effects("action");
        compare(a.length, 1);
        compare(a[0].actionId, "open");
        compare(a[0].listeners.join(","), F.ALICE + "," + F.BOB);
        compare(st(w, 100).view, "compact");
        // Middle click still toggles the card.
        w = user(w, { type: "click", button: "middle", target: "pill" }, 200);
        compare(st(w, 200).pinned, true);
        // In the card the body click sends the default action too.
        w = user(w, { type: "click", button: "left", target: "card" }, 300);
        compare(effects("action").length, 2);
        compare(st(w, 300).pinned, true);
        let off = show(F.world({ settingsPatch: { mouse: { clickOpensCard: false } } }), { id: "b" });
        off = user(off, { type: "click", button: "left", target: "pill" }, 100);
        compare(st(off, 100).view, "compact");
    }

    // "activate": a click on the body of a given activity wherever it is drawn (Debug hook).
    function test_activate_body_of_any_activity() {
        let w = show(F.world(), { id: "a" });
        w = show(w, { id: "b", defaultAction: "open" }, F.BOB, 10);
        verify(E.hasActivity(w, "b"));
        verify(!E.hasActivity(w, "nope"));
        // b is not drawn in the pill (a is older); activating it still sends its default action
        w = user(w, { type: "activate", id: "b" }, 100);
        compare(effects("action").length, 1);
        compare(effects("action")[0].id + ":" + effects("action")[0].actionId, "b:open");
        compare(effects("action")[0].listeners.join(","), F.BOB);
        // without a default action the activity's card opens, pinned
        w = user(w, { type: "activate", id: "a" }, 200);
        compare(st(w, 200).pinned, true);
        compare(pres(w, 200).card.id, "a");
        // a transient is dismissed; an unknown id does nothing
        const r = flash(w, { title: "Copied" }, F.BOB, 300);
        verify(E.hasActivity(r.world, r.result));
        w = user(r.world, { type: "activate", id: r.result }, 400);
        compare(effects("closed")[0].id + ":" + effects("closed")[0].reason, r.result + ":dismissed");
        w = user(w, { type: "activate", id: "nope" }, 500);
        compare(effects("closed").length, 1);
    }

    function test_card_buttons_emit_actions() {
        let w = show(F.world(), { id: "q", actions: [{ id: "allow", label: "Allow" }, { id: "deny", label: "Deny" }] });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        w = user(w, { type: "action", id: "q", actionId: "deny" }, 200);
        compare(effects("action")[0].actionId, "deny");
        w = user(w, { type: "action", id: "q", actionId: "unknown" }, 300);
        compare(effects("action").length, 1);
        compare(st(w, 300).pinned, true);                     // buttons do not close the card
    }

    // Built-in sources handle their own action ids (media raise, seek:<0..1>).
    function test_builtin_actions_position_and_length() {
        const media = "builtin:media";
        let w = show(F.world(), { id: "m", kind: "media", title: "Song", position: 61000, length: 200000,
                                  actions: [{ id: "playPause", label: "Pause" }] }, media);
        const p = pres(w, 10).primary;
        compare(p.position, 61000);
        compare(p.length, 200000);
        const before = effects("action").length;
        w = user(w, { type: "action", id: p.id, actionId: "raise" }, 100);
        w = user(w, { type: "action", id: p.id, actionId: "seek:0.2500" }, 110);
        w = user(w, { type: "action", id: p.id, actionId: "not valid!" }, 120);
        const fx = effects("action").slice(before);
        compare(fx.length, 2);
        compare(fx[0].actionId, "raise");
        compare(fx[1].actionId, "seek:0.2500");
        // A client may not invoke ids it did not declare.
        w = show(w, { id: "c", actions: [{ id: "ok", label: "OK" }] });
        w = user(w, { type: "action", id: "c", actionId: "raise" }, 130);
        compare(effects("action").length, before + 2);
    }

    // A built-in HUD may go over 100 % up to its maximum; clients stay in 0..1.
    function test_builtin_hud_maximum() {
        let r = flash(F.world(), { title: "125 %", progress: 1.25, maximum: 1.5 }, "builtin:osd");
        let t = pres(r.world, 10).transient;
        compare(t.progress, 1.25);
        compare(t.maximum, 1.5);
        r = flash(F.world(), { title: "200 %", progress: 2, maximum: 1.5 }, "builtin:osd");
        compare(pres(r.world, 10).transient.progress, 1.5);
        r = flash(F.world(), { title: "x", progress: 1.25, maximum: 1.5 });
        t = pres(r.world, 10).transient;
        compare(t.progress, 1);
        compare(t.maximum, 1);
    }

    function test_Q7_circle_click_swaps_and_middle_pins() {
        let w = show(F.world(), { id: "a" });
        w = show(w, { id: "b" }, F.BOB, 10);
        w = user(w, { type: "click", button: "left", target: "circle", id: "b" }, 100);
        compare(st(w, 100).primary, "b");
        compare(st(w, 100).secondary.join(","), "a");
        w = user(w, { type: "click", button: "middle", target: "circle", id: "a" }, 200);
        compare(st(w, 200).pinned, true);
        compare(pres(w, 200).card.id, "a");
        compare(st(w, 200).primary, "b");
    }

    // ---- hud clicks, expandable transients, freezing ----------------------------------------
    function test_hud_click_ends_transient() {
        let w = show(F.world(), { id: "a" });
        const r = flash(w, { title: "Copied" }, F.BOB, 0);
        w = user(r.world, { type: "click", button: "left", target: "pill" }, 500);
        compare(effects("closed")[0].reason, "dismissed");
        compare(effects("closed")[0].id, r.result);
        compare(st(w, 500).view, "compact");
    }

    function test_expandable_transient_card() {
        let w = F.world();
        const r = flash(w, { kind: "notification", title: "Mail", body: "Hello", expandable: true,
                             actions: [{ id: "reply", label: "Reply" }] }, "builtin:notifications", 0);
        w = user(r.world, { type: "click", button: "left", target: "pill" }, 100);
        compare(st(w, 100).pinned, true);
        compare(pres(w, 100).card.cardType, "transient");
        verify(w.queue.shown.held);
        w = tick(w, 60000);
        compare(st(w, 60000).view, "expanded");               // stays while expanded
        w = user(w, { type: "key", key: "Escape" }, 60000);
        compare(st(w, 60000).view, "hud");
        w = tick(w, 61000);
        compare(st(w, 61000).view, "idle");                   // leaves 1 s after the card closed
    }

    function test_Q10_hover_freezes_transient() {
        let w = flash(F.world(), { title: "x" }, F.ALICE, 0).world;
        w = user(w, { type: "hover", target: "pill" }, 1000);
        w = tick(w, 30000);
        compare(st(w, 30000).view, "hud");
        w = user(w, { type: "leave" }, 30000);
        w = tick(w, 31499);
        compare(st(w, 31499).view, "hud");
        w = tick(w, 31500);
        compare(st(w, 31500).view, "idle");
    }

    // ---- alerts -----------------------------------------------------------------
    function test_Q14_T11_T12_alert() {
        let w = show(F.world(), { id: "a", title: "A", alert: true });
        compare(st(w).view, "expanded");
        compare(pres(w).expandMode, "alert");
        compare(st(w).pinned, false);
        w = tick(w, 3999);
        compare(st(w, 3999).view, "expanded");
        w = tick(w, 4000);
        compare(st(w, 4000).view, "compact");
        // Pointer over the alert card when it times out → peek.
        let p = show(F.world(), { id: "a", alert: true });
        p = user(p, { type: "hover", target: "card", id: "a" }, 1000);
        p = tick(p, 4000);
        compare(pres(p, 4000).expandMode, "peek");
    }

    function test_Q14_alert_preempts_flash() {
        let w = flash(F.world(), { title: "long", duration: 5 }, F.BOB, 0).world;
        w = show(w, { id: "a", alert: true }, F.ALICE, 1000);
        compare(pres(w, 1000).expandMode, "alert");
        compare(w.queue.shown, null);
        compare(w.queue.waiting[0].remaining, 4000);          // re-queued
        w = tick(w, 5000);
        compare(st(w, 5000).view, "hud");                     // shown again after the alert
    }

    function test_Q14_alert_while_card_open() {
        let w = show(F.world(), { id: "a" });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        w = show(w, { id: "b", alert: true }, F.BOB, 200);
        compare(pres(w, 200).card.id, "a");                   // other alerts are dropped
        compare(pres(w, 200).banner, null);
        w = show(w, { id: "c", alert: true, priority: "critical" }, F.BOB, 300);
        compare(pres(w, 300).card.id, "a");
        compare(pres(w, 300).banner.id, "c");                 // critical → banner in the header
        w = tick(w, 4300);
        compare(pres(w, 4300).banner, null);
    }

    // ---- removal and replacement of the primary -----------------------------------------
    function test_Q15_T13_pinned_card_stability() {
        let w = show(F.world(), { id: "a", title: "A" });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        w = show(w, { id: "h", priority: "high" }, F.BOB, 200);       // queue change
        compare(st(w, 200).pinned, true);
        compare(pres(w, 200).card.id, "a");
        w = update(w, "a", { title: "A2" }, F.ALICE, 300);
        compare(pres(w, 300).card.title, "A2");
        w = end(w, "a", { status: "success", dismissAfter: 5 }, F.ALICE, 400);
        compare(pres(w, 400).card.ended, true);               // shows ended content
        compare(pres(w, 400).card.trailing.value, "check");
        w = tick(w, 5400);
        compare(st(w, 5400).expanded, false);                 // removed → card closes
        compare(st(w, 5400).view, "compact");
    }

    // ---- HUD in place --------------------------------------------------------------------
    function test_Q8_hud_in_card_header_and_waiting_flash() {
        let w = show(F.world(), { id: "a" });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        w = flash(w, { kind: "hud", progress: 0.4, mergeKey: "hud.volume" }, F.OSD, 200).world;
        compare(st(w, 200).view, "expanded");
        compare(pres(w, 200).hudInPlace.progress, 0.4);
        const f = flash(w, { title: "Copied" }, F.BOB, 300);
        w = f.world;
        compare(w.queue.waiting.length, 1);
        w = tick(w, 1700);                                    // HUD leaves
        compare(pres(w, 1700).hudInPlace, null);
        compare(w.queue.waiting.length, 1);                   // still waiting: the card is open
        w = user(w, { type: "key", key: "Escape" }, 1800);
        compare(st(w, 1800).view, "hud");
        compare(pres(w, 1800).transient.id, f.result);
    }

    function test_Q8_hud_in_critical_trailing() {
        let w = show(F.world(), { id: "crit", priority: "critical", title: "Call" });
        w = flash(w, { kind: "hud", progress: 0.5 }, F.OSD, 100).world;
        compare(st(w, 100).view, "compact");
        compare(pres(w, 100).hudInPlace.kind, "hud");
        const base = pres(show(F.world(), { id: "crit", priority: "critical", title: "Call" }), 100).main.width;
        verify(pres(w, 100).main.width >= base);
    }

    // ---- idle card, host timer --------------------------------------------------------
    function test_T14_V5_idle_card_and_quick_timer() {
        let w = F.world({ preset: "three-part" });
        compare(pres(w).idleMode, "threePart");
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        compare(st(w, 100).view, "expanded");
        compare(st(w, 100).pinned, true);
        const p = pres(w, 100);
        verify(p.idleCard);
        compare(p.idleTimers.join(","), "5,15,25");
        w = user(w, { type: "action", actionId: "eyot.timer.start:5" }, 200);
        compare(st(w, 200).view, "compact");
        const id = st(w, 200).primary;
        verify(id.indexOf("eyot.timer.") === 0);
        const c = pres(w, 200).primary;
        compare(c.kind, "timer");
        compare(c.countdown, at(200) + 300000);
        compare(c.trailing.type, "countdown");
        // Hidden idle has no idle card.
        let hidden = user(F.world(), { type: "click", button: "left", target: "pill" }, 100);
        compare(st(hidden, 100).view, "idle");
        // The timer source off: no quick timers.
        let off = F.world({ preset: "three-part", settingsPatch: { sources: { timer: { enabled: false } } } });
        off = user(off, { type: "click", button: "left", target: "pill" }, 100);
        compare(pres(off, 100).idleTimers.length, 0);
    }

    function test_host_timer_card_actions() {
        let w = show(F.world(), { id: "tea", kind: "timer", title: "Tea", countdown: at(600000) });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        const actions = pres(w, 100).card.actions.map(function (a) { return a.id; });
        compare(actions.join(","), "eyot.timer.add,eyot.timer.toggle,eyot.timer.cancel");
        w = user(w, { type: "action", id: "tea", actionId: "eyot.timer.toggle" }, 1000);
        compare(pres(w, 1000).card.timer.paused, true);
        compare(pres(w, 1000).card.timer.remaining, 599000);
        compare(pres(w, 1000).card.actions[1].label, "Resume");
        compare(effects("action").length, 0);                 // handled by the host
        w = user(w, { type: "action", id: "tea", actionId: "eyot.timer.cancel" }, 2000);
        compare(effects("closed")[0].reason, "dismissed");
        compare(st(w, 2000).view, "idle");
    }

    // ---- dismiss all ---------------------------------------------------------------------
    function test_Q18a_dismiss_all_from_the_card_and_the_list() {
        let w = show(F.world(), { id: "a", title: "Alpha", actions: [{ id: "go", label: "Go" }] });
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        let p = pres(w, 100);
        compare(p.card.dismissAll, false);                         // one activity: nothing to bulk-dismiss
        compare(p.dismissAll.button, false);
        w = show(w, { id: "b" }, F.BOB, 200);
        w = show(w, { id: "c" }, F.BOB, 300);
        p = pres(w, 300);
        compare(p.card.dismissAll, true);                          // second action of the bottom row
        compare(JSON.stringify(p.dismissAll), JSON.stringify({ total: 3, dismissible: 3, kept: 0, button: true }));
        const before = L.cardTarget({ type: "activity", layout: "standard", actions: [], dismissAll: false,
                                      regions: p.card.regions, content: p.card }, w.tokens, F.measure, {}).contentHeight;
        const after = L.cardTarget({ type: "activity", layout: "standard", actions: [], dismissAll: true,
                                     regions: p.card.regions, content: p.card }, w.tokens, F.measure, {}).contentHeight;
        verify(after > before);                                    // its row is counted
        // the "+N" counter opens the list card, which offers it too
        w = user(w, { type: "click", button: "left", target: "card", id: "a", zone: "overflow" }, 400);
        p = pres(w, 400);
        verify(p.listCard !== null);
        compare(p.dismissAll.button, true);
        w = user(w, { type: "dismissAll", target: "card" }, 500);
        compare(effects("closed").map(function (e) { return e.id + ":" + e.reason; }).join(","),
                "a:dismissed,b:dismissed,c:dismissed");
        p = pres(w, 500);
        compare(p.menu, null);                                     // nothing protected: no confirmation
        compare(p.view, "idle");
    }

    // A full row of own actions or a media card keeps the row as it is.
    function test_Q18a_no_button_on_full_rows_and_media() {
        const three = [{ id: "x", label: "X" }, { id: "y", label: "Y" }, { id: "z", label: "Z" }];
        let w = show(F.world(), { id: "a", actions: three });
        w = show(w, { id: "b" }, F.BOB, 10);
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        compare(pres(w, 100).card.dismissAll, false);
        let m = show(F.world(), { id: "m", kind: "media", title: "Song" });
        m = show(m, { id: "b" }, F.BOB, 10);
        m = user(m, { type: "click", button: "left", target: "pill" }, 100);
        compare(pres(m, 100).card.layout, "media");
        compare(pres(m, 100).card.dismissAll, false);
    }

    // Critical and sticky activities stay until the user confirms in the menu; a double click
    // on "Dismiss all" does not confirm.
    function test_Q18a_protected_need_confirmation() {
        let w = show(F.world(), { id: "a", title: "Alpha" });
        w = show(w, { id: "crit", title: "Battery", priority: "critical" }, F.BOB, 10);
        w = show(w, { id: "vault", title: "Vault", sticky: true }, F.BOB, 20);
        w = user(w, { type: "rightClick", target: "pill" }, 100);
        let m = pres(w, 100).menu;
        compare(m.items.map(function (i) { return i.id; }).join(","), "dismiss,dismissAll,swap,pause,settings");
        w = user(w, { type: "menu", item: "dismissAll" }, 200);
        compare(effects("closed").map(function (e) { return e.id + ":" + e.reason; }).join(","), "a:dismissed");
        m = pres(w, 200).menu;
        compare(m.items.map(function (i) { return i.id; }).join(","), "dismissAllConfirm,cancel");
        compare(m.items[0].count, 2);
        compare(m.items[0].label, "Also dismiss 2 important");
        compare(pres(w, 200).keyboard, "onDemand");
        w = user(w, { type: "menu", item: "dismissAllConfirm" }, 200 + P.CONFIRM_GUARD_MS - 1);
        compare(effects("closed").length, 1);                      // too soon: a double click
        verify(pres(w, 700).menu !== null);
        w = user(w, { type: "menu", item: "cancel" }, 800);
        compare(pres(w, 800).menu, null);
        compare(w.queue.ongoing.length, 2);
        // from the card button: the confirmation opens below the card; Escape keeps them
        w = user(w, { type: "dismissAll", target: "card" }, 900);
        compare(effects("closed").length, 1);
        compare(pres(w, 900).menu.items[0].id, "dismissAllConfirm");
        w = user(w, { type: "key", key: "Escape" }, 950);
        compare(pres(w, 950).menu, null);
        w = user(w, { type: "dismissAll", target: "card" }, 1000);
        w = user(w, { type: "menu", item: "dismissAllConfirm" }, 1000 + P.CONFIRM_GUARD_MS);
        compare(effects("closed").map(function (e) { return e.id + ":" + e.reason; }).join(","),
                "a:dismissed,crit:dismissed,vault:dismissed");
        compare(pres(w, 1500).menu, null);
        // a confirmation whose activities left by themselves closes
        w = show(w, { id: "s", sticky: true }, F.BOB, 2000);
        w = show(w, { id: "t" }, F.BOB, 2010);
        w = user(w, { type: "dismissAll", target: "card" }, 2100);
        verify(pres(w, 2100).menu !== null);
        w = end(w, "s", { dismissAfter: 0 }, F.BOB, 2200);
        compare(pres(w, 2200).menu, null);
        // a stray confirmation without an open one does nothing
        w = show(w, { id: "u", priority: "critical" }, F.BOB, 2300);
        w = user(w, { type: "menu", item: "dismissAllConfirm" }, 3000);
        compare(w.queue.ongoing.length, 1);
    }

    // ---- context menu ------------------------------------------------------------------
    function test_context_menu() {
        let w = show(F.world(), { id: "a", title: "Alpha" });
        w = user(w, { type: "rightClick", target: "pill" }, 100);
        let m = pres(w, 100).menu;
        compare(m.items.map(function (i) { return i.id; }).join(","), "dismiss,pause,settings");
        compare(m.items[0].label, "Dismiss “Alpha”");
        compare(pres(w, 100).keyboard, "onDemand");
        w = user(w, { type: "key", key: "Escape" }, 150);
        compare(pres(w, 150).menu, null);
        w = show(w, { id: "b" }, F.BOB, 200);
        w = user(w, { type: "rightClick", target: "circle", id: "b" }, 300);
        m = pres(w, 300).menu;
        compare(m.id, "b");
        compare(m.items.map(function (i) { return i.id; }).join(","), "dismiss,dismissAll,swap,pause,settings");
        compare(m.items[0].title, "b");
        w = user(w, { type: "menu", item: "dismiss", id: "b" }, 400);
        compare(effects("closed")[0].id + ":" + effects("closed")[0].reason, "b:dismissed");
        compare(pres(w, 400).menu, null);
        w = user(w, { type: "menu", item: "settings" }, 500);
        compare(effects("settings").length, 1);
        w = user(w, { type: "rightClick", target: "pill" }, 600);
        w = user(w, { type: "click", button: "left", target: "outside" }, 700);
        compare(pres(w, 700).menu, null);
    }

    // ---- wheel -----------------------------------------------------------------------
    function test_I4_I5_wheel() {
        let w = show(F.world(), { id: "a" });
        w = show(w, { id: "b" }, F.ALICE, 10);
        w = show(w, { id: "c" }, F.ALICE, 20);
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 60 } }, 100);
        compare(st(w, 100).primary, "a");                     // half a step: nothing yet
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 60 } }, 110);
        compare(st(w, 110).primary, "b");                     // one step of 120 → cycle
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } }, 200);
        compare(st(w, 200).primary, "b");                     // rate cap 150 ms
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } }, 300);
        compare(st(w, 300).primary, "c");
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 }, shift: true }, 500);
        compare(st(w, 500).primary, "a");                     // Shift+wheel swaps with the circle
        w = user(w, { type: "wheel", target: "pill", pixelDelta: { x: 0, y: -40 } }, 700);
        w = user(w, { type: "wheel", target: "pill", pixelDelta: { x: 0, y: -80 } }, 710);
        compare(st(w, 710).primary, "c");                     // pixel deltas accumulate too
        let none = show(F.world({ settingsPatch: { mouse: { wheel: "none" } } }), { id: "a" });
        none = show(none, { id: "b" }, F.ALICE, 10);
        none = user(none, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } }, 100);
        compare(st(none, 100).primary, "a");
    }

    function test_I4_kind_wheel_handlers() {
        let w = show(F.world(), { id: "tea", kind: "timer", countdown: at(600000) });
        w = user(w, { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } }, 1000);
        compare(pres(w, 1000).primary.countdown, at(1000) + 599000 + 60000);
        let m = show(F.world(), { id: "eyot.media", kind: "media", playing: true }, F.MEDIA);
        m = user(m, { type: "wheel", target: "pill", angleDelta: { x: 0, y: -240 } }, 100);
        const e = effects("wheel");
        compare(e.length, 1);
        compare(e[0].steps, -2);
        compare(e[0].listeners.join(","), F.MEDIA);
    }

    // ---- overflow ------------------------------------------------------------------------
    function test_Q6_overflow_list_card() {
        let w = show(F.world(), { id: "a", title: "A" });
        w = show(w, { id: "b", title: "B" }, F.ALICE, 10);
        w = show(w, { id: "c", title: "C" }, F.ALICE, 20);
        w = user(w, { type: "click", button: "left", target: "pill" }, 100);
        compare(pres(w, 100).card.overflow, 1);
        w = user(w, { type: "click", button: "left", target: "card", zone: "overflow" }, 200);
        const list = pres(w, 200).listCard;
        compare(list.map(function (x) { return x.id; }).join(","), "a,b,c");
        verify(list[0].primary);
        w = user(w, { type: "select", id: "c" }, 300);
        compare(st(w, 300).primary, "c");
        compare(pres(w, 300).card.id, "c");
    }

    // ---- slot derivation, privacy ---------------------------------------------
    function test_slot_derivation() {
        let w = show(F.world(), { id: "img", image: "/tmp/a.png", icon: "x", progress: 0.3 });
        let c = pres(w).primary;
        compare(c.leading.type, "image");
        compare(c.trailing.type, "ring");
        compare(c.minimal.type, "ring");                     // trailing data if a ring
        w = show(F.world(), { id: "icon", icon: "folder", indeterminate: true });
        c = pres(w).primary;
        compare(c.leading.value, "folder");
        compare(c.trailing.type, "spinner");
        compare(c.minimal.value, "folder");                  // else the leading icon
        w = show(F.world(), { id: "glyph", kind: "privacy", countup: at(-5000) });
        c = pres(w).primary;
        compare(c.leading.value, "mic");
        compare(c.trailing.type, "countup");
        w = show(F.world(), { id: "none" });
        compare(pres(w).primary.trailing.type, "none");
        w = show(F.world(), { id: "own", leading: { type: "text", value: "42" }, minimal: { type: "glyph", value: "bell" } });
        compare(pres(w).primary.leading.value, "42");
        compare(pres(w).primary.minimal.value, "bell");
    }

    function test_M7_status_glyphs() {
        const glyph = function (status) {
            let w = show(F.world(), { id: "x" });
            w = end(w, "x", { status: status, dismissAfter: 3 }, F.ALICE, 10);
            return pres(w, 10).primary.trailing;
        };
        compare(glyph("success").value, "check");
        compare(glyph("success").color, "positive");
        compare(glyph("error").value, "cross");
        compare(glyph("error").color, "negative");
        compare(glyph("cancelled").value, "dash");
        compare(glyph("").type, "none");
    }

    function test_S13_private_content() {
        let w = show(F.world(), { id: "p", title: "Message", subtitle: "From Bob", body: "secret", private: true });
        w = user(w, { type: "click", button: "left", target: "pill" }, 10);
        let c = pres(w, 10).card;
        compare(c.compactSubtitle, false);
        compare(c.cardMasked, false);
        compare(c.regions.center.length, 2);
        w = F.step(E.setEnvironment(w, { sharing: true }, at(20)));
        c = pres(w, 20).card;
        compare(c.cardMasked, true);
        compare(c.regions.center.length, 1);                  // title only
        compare(c.regions.bottom.length, 0);
    }

    function test_card_regions_layouts() {
        let w = show(F.world(), { id: "s", title: "T", subtitle: "S", body: "B", progress: 0.5,
                                  actions: [{ id: "x", label: "X" }] });
        w = user(w, { type: "click", button: "left", target: "pill" }, 10);
        let c = pres(w, 10).card;
        compare(c.layout, "standard");
        compare(c.regions.center.map(function (s) { return s.role; }).join(","), "title,subtitle");
        compare(c.regions.bottom.map(function (s) { return s.role || s.type; }).join(","), "body,progress");
        compare(c.regions.trailing[0].type, "ring");
        let m = show(F.world(), { id: "m", kind: "media", title: "Song", image: "/tmp/a.png", progress: 0.2 });
        m = user(m, { type: "click", button: "left", target: "pill" }, 10);
        compare(pres(m, 10).card.layout, "media");
        let e = show(F.world(), { id: "e", title: "T", expanded: { layout: "standard", bottom: [{ type: "text", value: "own" }] } });
        e = user(e, { type: "click", button: "left", target: "pill" }, 10);
        compare(pres(e, 10).card.regions.bottom[0].value, "own");
    }

    // ---- presentation basics ----------------------------------------------------------
    function test_V2_three_part_compact_keeps_clock() {
        let w = F.world({ preset: "three-part" });
        w = F.step(E.setEnvironment(w, { clock: { timeText: "12:34", dateText: "Mon, 1 June" } }, at()));
        const idle = pres(w).main;                            // idle: date | time | status (mirrored)
        compare(idle.parts.center, 5 * 7);
        compare(idle.parts.leading, "Mon, 1 June".length * 7);
        compare(idle.parts.trailing, idle.parts.leading);
        compare(idle.width % 8, 0);
        w = show(w, { id: "a", title: "Hi" });
        const p = pres(w);
        compare(p.view, "compact");
        compare(p.main.parts.center, 5 * 7);                  // the time keeps the centre
        compare(p.main.parts.leading, p.main.parts.trailing);  // mirrored parts
    }

    function test_get_state_dictionary() {
        let w = show(F.world(), { id: "a" });
        const s = st(w);
        compare(Object.keys(s).sort().join(","), "count,expanded,paused,pinned,primary,secondary,view");
        compare(s.count, 1);
        compare(s.secondary.length, 0);
    }

    function test_status_cluster_passthrough() {
        let w = F.step(E.setEnvironment(F.world(), { privacy: { microphone: true }, dnd: true,
                                                     status: { layout: "us", layoutCount: 2 } }, at()));
        const s = pres(w).status;
        compare(s.mic, true);
        compare(s.camera, false);
        compare(s.dnd, true);
        compare(s.layout, "us");
        compare(s.dots, true);
    }
}
