// SPDX-License-Identifier: GPL-3.0-or-later
//
// Notification mirror mapping (qml/sources/activity/notifications.mjs) and finished-timer
// detection (timer.mjs) against the real engine.

import QtQuick
import QtTest

import "../../qml/sources/activity/notifications.mjs" as Notifications
import "../../qml/sources/activity/timer.mjs" as Timer
import "../../qml/logic/engine.mjs" as Engine

TestCase {
    name: "ActivityNotifications"

    function note(extra) {
        return Object.assign({ id: 7, app: "Mail", replacesId: 0, icon: "mail-unread", summary: "New <b>message</b>",
                               body: "Hello &amp; welcome<br/>Line two <a href=\"x\">link</a>",
                               actions: ["default", "Open", "reply", "Reply", "bad id!", "X"],
                               hints: { urgency: 1, "desktop-entry": "org.example.Mail" }, timeout: -1 }, extra || {});
    }

    function test_flash() {
        const p = Notifications.toFlash(note(), { duration: 5, showBody: true, denyList: [] }, false);
        compare(p.kind, "notification");
        compare(p.private, true);
        compare(p.expandable, true);
        compare(p.title, "New message");
        compare(p.subtitle, "Mail");
        compare(p.body, "Hello & welcome\nLine two link");
        compare(p.icon, "mail-unread");
        compare(p.duration, 5);
        compare(p.mergeKey, "n7");
        compare(p.defaultAction, "default");
        compare(p.actions.length, 1);
        compare(p.actions[0].id, "reply");
        verify(p.priority === undefined);
    }

    function test_rules() {
        compare(Notifications.toFlash(note(), {}, true), null);                                  // inhibited
        compare(Notifications.toFlash(note(), { denyList: ["org.example.mail"] }, false), null);  // deny list
        compare(Notifications.toFlash(note(), { showBody: false }, false).body, "");
        compare(Notifications.toFlash(note({ hints: { urgency: 2 } }), {}, false).priority, "high");
        compare(Notifications.toFlash(note({ replacesId: 3 }), {}, false).mergeKey, "n3");
        compare(Notifications.toFlash(note({ summary: "", body: "" }), {}, false), null);
        verify(Notifications.toFlash(note({ icon: "" }), {}, false).icon === undefined);
        compare(Notifications.iconOf("file:///tmp/a%20b.png", {}), "/tmp/a b.png");
        compare(Notifications.iconOf("https://example.org/x.png", { "image-path": "dialog-information" }), "dialog-information");
        compare(Notifications.stripMarkup("&#65;&#x42;&bogus; <img src=x>"), "AB&bogus;");
    }

    function test_timer_finished_detection() {
        let w = Engine.createWorld({});
        const t0 = 1000000;
        const r = Engine.apiShow(w, { id: "tea", kind: "timer", title: "Tea", countdown: t0 + 60000 }, ":1.5", t0);
        verify(!r.error, JSON.stringify(r));
        w = r.world;
        const measure = function (text) { return String(text).length * 7; };
        compare(Timer.newlyFinished(Engine.present(w, t0, measure), []).length, 0);
        const done = Engine.tick(w, t0 + 60001);
        const p = Engine.present(done.world, t0 + 60001, measure);
        const ids = Timer.newlyFinished(p, []);
        compare(ids, ["tea"]);
        compare(Timer.newlyFinished(p, Timer.remember([], ids)).length, 0);
    }

    function test_timer_finished_effect_when_hidden() {
        // The model reports a finished timer even when more important activities hide it.
        let w = Engine.createWorld({});
        const t0 = 1000000;
        let r = Engine.apiShow(w, { id: "tea", kind: "timer", title: "Tea", countdown: t0 + 60000 }, ":1.5", t0);
        verify(!r.error, JSON.stringify(r));
        w = r.world;
        for (let i = 0; i < 3; i++) {
            r = Engine.apiShow(w, { id: "c" + i, kind: "call", priority: "critical", title: "Call " + i }, ":1.6", t0);
            verify(!r.error, JSON.stringify(r));
            w = r.world;
        }
        const done = Engine.tick(w, t0 + 60001);
        const fx = done.effects.filter(function (e) { return e.type === "timerFinished"; });
        compare(fx.length, 1);
        compare(fx[0].id, "tea");
        compare(Engine.tick(done.world, t0 + 60002).effects.filter(function (e) {
            return e.type === "timerFinished"; }).length, 0);
    }
}
