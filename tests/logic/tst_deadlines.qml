// SPDX-License-Identifier: GPL-3.0-or-later
//
// Deadlines (display ticks) and engine invariants under random event
// sequences (limits, single close per activity, no deadline in the past).

import QtQuick
import QtTest

import "../../qml/logic/deadlines.mjs" as D
import "../../qml/logic/engine.mjs" as E
import "../../qml/logic/presenter.mjs" as P
import "../../qml/logic/queue.mjs" as Q
import "fixtures.mjs" as F

TestCase {
    name: "Deadlines"

    readonly property real t0: F.T0

    function at(dt) {
        return t0 + (dt || 0);
    }

    function test_countdown_text_changes() {
        compare(D.nextCountdownChange(at(2500), at(0), false), at(500));
        compare(D.nextCountdownChange(at(2000), at(0), false), at(1000));
        compare(D.nextCountdownChange(at(1), at(0), false), at(1));
        compare(D.nextCountdownChange(at(0), at(0), false), 0);          // finished: static "0:00"
        // Circle: minutes until the last minute, then seconds.
        compare(D.nextCountdownChange(at(125000), at(0), true), at(5000));
        compare(D.nextCountdownChange(at(60000), at(0), true), at(1000));
        compare(D.nextCountdownChange(at(59000), at(0), false), at(1000));
        compare(D.nextCountupChange(at(-2300), at(0)), at(700));
        compare(D.nextCountupChange(at(500), at(0)), at(500));
    }

    function test_format_helpers() {
        compare(P.formatDuration(0), "0:00");
        compare(P.formatDuration(1), "0:01");                // rounded up
        compare(P.formatDuration(65000), "1:05");
        compare(P.formatDuration(3600000), "1:00:00");
        compare(P.formatDuration(3599001), "1:00:00");
        compare(P.formatShort(25 * 60000), "25m");
        compare(P.formatShort(60000), "1m");
        compare(P.formatShort(45000), "45s");
        compare(P.formatElapsed(61999), "1:01");
    }

    // At rest nothing is armed (classic: hidden idle, no clock).
    function test_P1_idle_arms_nothing() {
        const w = F.world();
        compare(D.nextDeadline(w, at()), 0);
        compare(D.nextDisplayTick(E.present(w, at(), F.measure), at()), 0);
        // A steady compact activity without countdown arms nothing either.
        const c = F.step(E.apiShow(w, { id: "a", title: "A", progress: 0.4 }, F.ALICE, at()));
        compare(D.nextDeadline(c, at()), t0 + 28800000);     // only its ttl
        compare(D.nextDisplayTick(E.present(c, at(), F.measure), at()), 0);
    }

    // The three-part capsule re-measures at the date change, nothing else at rest.
    function test_date_change_only_when_the_date_is_shown() {
        const env = { clock: { timeText: "10:00", dateText: "Mon, 1 June", nextDateChange: at(3600000) } };
        const tp = F.world({ preset: "three-part", env: env });
        compare(D.nextDeadline(tp, at()), at(3600000));
        const glass = F.world({ preset: "glass", env: env });
        compare(D.nextDeadline(glass, at()), 0);
        const busy = F.step(E.apiShow(tp, { id: "a" }, F.ALICE, at()));
        compare(D.nextDeadline(busy, at()), t0 + 28800000);  // compact: the date is not shown
    }

    function test_display_tick_visible_countdowns_only() {
        let w = F.step(E.apiShow(F.world(), { id: "t", kind: "timer", countdown: at(25 * 60000 + 300) }, F.ALICE, at()));
        compare(D.nextDisplayTick(E.present(w, at(), F.measure), at()), at(300));
        // In a circle the text changes once a minute.
        w = F.step(E.apiShow(w, { id: "hi", priority: "high" }, F.ALICE, at(10)));
        compare(E.apiState(w, at(10)).secondary.join(","), "t");
        compare(D.nextDisplayTick(E.present(w, at(10), F.measure), at(10)), at(300));
        compare(D.nextDisplayTick(E.present(w, at(400), F.measure), at(400)), at(60300));
        // A paused host timer shows a static remaining time.
        let p = F.step(E.apiShow(F.world(), { id: "t", kind: "timer", countdown: at(60000) }, F.ALICE, at()));
        p = F.step(E.user(p, { type: "click", button: "left", target: "pill" }, at(100)));
        p = F.step(E.user(p, { type: "action", id: "t", actionId: "eyot.timer.toggle" }, at(200)));
        compare(D.nextDisplayTick(E.present(p, at(200), F.measure), at(200)), 0);
        // Hidden island: nothing ticks.
        let h = F.step(E.apiShow(F.world(), { id: "t", countdown: at(60000) }, F.ALICE, at()));
        h = F.step(E.user(h, { type: "menu", item: "pause" }, at(10)));
        compare(E.apiState(h, at(10)).view, "hidden");
        compare(D.nextDisplayTick(E.present(h, at(10), F.measure), at(10)), 0);
        // A countup in the card.
        let c = F.step(E.apiShow(F.world(), { id: "rec", kind: "recording", countup: at(-1500) }, F.ALICE, at()));
        c = F.step(E.user(c, { type: "click", button: "left", target: "pill" }, at(0)));
        compare(D.nextDisplayTick(E.present(c, at(0), F.measure), at(0)), at(500));
    }

    function test_ui_deadlines() {
        let w = F.step(E.apiShow(F.world(), { id: "a", alert: true }, F.ALICE, at()));
        compare(D.nextDeadline(w, at()), at(4000));                     // alert end
        w = F.step(E.tick(w, at(4000)));
        w = F.step(E.user(w, { type: "hover", target: "pill" }, at(5000)));
        compare(D.nextDeadline(w, at(5000)), at(5400));                 // hover delay
        w = F.step(E.tick(w, at(5400)));
        w = F.step(E.user(w, { type: "leave" }, at(6000)));
        compare(D.nextDeadline(w, at(6000)), at(6160));                 // leave grace
    }

    // ---- random event sequences -------------------------------------------------------------
    // A small deterministic generator (LCG), so failures are reproducible.
    function rng(seed) {
        let s = seed >>> 0;
        return function () {
            s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
            return s / 4294967296;
        };
    }

    function pick(r, list) {
        return list[Math.floor(r() * list.length)];
    }

    function test_invariants_under_random_sequences() {
        const owners = [":1.1", ":1.2", ":1.3", "builtin:osd", "builtin:media"];
        const kinds = ["generic", "media", "timer", "progress", "call", "status", "notification"];
        const prios = ["low", "normal", "normal", "high", "critical"];
        for (let seed = 1; seed <= 8; seed++) {
            const r = rng(seed);
            let w = F.world({ settingsPatch: { queue: { maxCircles: 1 + (seed % 2) } } });
            let now = t0;
            const closedOnce = {};
            const live = {};
            for (let i = 0; i < 300; i++) {
                now += Math.floor(r() * 900);
                const op = r();
                let res = null;
                const owner = pick(r, owners);
                const id = (owner.indexOf("builtin:") === 0 ? "eyot." : "x.") + Math.floor(r() * 40);
                if (op < 0.30) {
                    res = E.apiShow(w, { id: id, kind: pick(r, kinds), priority: pick(r, prios), title: "t" + i,
                                         timeout: r() < 0.3 ? 5 : 0, staleAfter: r() < 0.2 ? 3 : 0,
                                         countdown: r() < 0.2 ? now + 20000 : 0, alert: r() < 0.1,
                                         sticky: r() < 0.1, dismissAfterEnd: r() < 0.3 ? 2 : 0 }, owner, now);
                } else if (op < 0.40) {
                    res = E.apiUpdate(w, id, { title: "u" + i, progress: r() }, owner, now);
                } else if (op < 0.50) {
                    res = E.apiEnd(w, id, { status: "success" }, owner, now);
                } else if (op < 0.68) {
                    res = E.apiFlash(w, { kind: pick(r, ["hud", "status", "generic"]), title: "f" + i,
                                          mergeKey: r() < 0.5 ? "m" + Math.floor(r() * 3) : "",
                                          progress: r() < 0.5 ? r() : -1, priority: pick(r, prios) }, owner, now);
                } else if (op < 0.85) {
                    const st = E.apiState(w, now);
                    const ev = pick(r, [
                        { type: "hover", target: "pill" }, { type: "leave" },
                        { type: "click", button: "left", target: "pill" },
                        { type: "click", button: "middle", target: "pill" },
                        { type: "click", button: "left", target: "card" },
                        { type: "click", button: "left", target: "circle", id: st.secondary[0] || "" },
                        { type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } },
                        { type: "key", key: "Escape" }, { type: "focusOut" },
                        { type: "rightClick", target: "pill" }, { type: "menu", item: "dismiss", id: st.primary }
                    ]);
                    res = E.user(w, ev, now);
                } else if (op < 0.88) {
                    res = E.disconnect(w, owner, now);
                } else {
                    res = E.tick(w, now);
                }
                if (res.error) continue;
                w = res.world;
                for (let k = 0; k < res.effects.length; k++) {
                    const e = res.effects[k];
                    if (e.type !== "closed") continue;
                    const key = e.id + "@" + (live[e.id] || 0);
                    verify(!closedOnce[key], "closed twice: " + key + " seed " + seed);
                    closedOnce[key] = true;
                    live[e.id] = (live[e.id] || 0) + 1;
                    verify(Q.find(w.queue, e.id) === null || Q.find(w.queue, e.id).created >= now,
                           "closed but still present: " + e.id);
                }
                // Invariants.
                verify(w.queue.ongoing.length <= 32);
                verify(w.queue.waiting.length <= 16);
                const s = E.apiState(w, now);
                verify(P.VIEWS.indexOf(s.view) >= 0);
                if (s.primary) verify(Q.find(w.queue, s.primary) !== null);
                verify(s.secondary.length <= 2);
                if (w.queue.chosen) verify(Q.find(w.queue, w.queue.chosen) !== null);
                const p = E.present(w, now, F.measure);
                compare(p.main.width % 2, 0);
                verify(p.main.width <= 408);
                // Applying the due deadlines never leaves one in the past.
                const due = D.nextDeadline(w, now);
                if (due > 0 && due <= now) {
                    const tw = E.tick(w, now).world;
                    const again = D.nextDeadline(tw, now);
                    verify(again === 0 || again > now, "deadline stuck at " + again + " (now " + now + ") seed " + seed);
                }
            }
        }
    }
}
