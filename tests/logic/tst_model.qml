// SPDX-License-Identifier: GPL-3.0-or-later
//
// IslandModel, the QML wrapper: the contract (methods, errors, signals per listener),
// one deadline timer armed to the nearest expiry, presentation replaced only on
// change, display ticks for visible countdowns.

import QtQuick
import QtTest

import "../../qml/core"
import "../../qml/logic/tokens.mjs" as T
import "../../qml/logic/schema.mjs" as S
import "fixtures.mjs" as F

TestCase {
    id: tc
    name: "IslandModel"

    property real fakeNow: F.T0

    Component {
        id: modelComponent
        IslandModel {}
    }

    function make(extra) {
        const props = Object.assign({
            clock: function () { return tc.fakeNow; },
            measure: F.measure,
            tokens: T.defaultTokens("classic")
        }, extra || {});
        return createTemporaryObject(modelComponent, tc, props);
    }

    function spy(target, signalName) {
        return createTemporaryQmlObject("import QtTest; SignalSpy {}", tc, "spy-" + signalName);
    }

    function watch(target, signalName) {
        const s = spy(target, signalName);
        s.target = target;
        s.signalName = signalName;
        return s;
    }

    function init() {
        fakeNow = F.T0;
    }

    function test_show_update_end_and_errors() {
        const m = make();
        const id = m.show({ id: "app.copy", title: "Copy", progress: 0.1 }, F.ALICE);
        compare(id, "app.copy");
        compare(m.lastError, "");
        compare(m.state().view, "compact");
        compare(m.activityCount, 1);
        verify(m.update("app.copy", { progress: 0.5 }, F.ALICE));
        compare(m.presentation.primary.progress, 0.5);
        compare(m.update("nope", { title: "x" }, F.ALICE), false);
        compare(m.lastError, "UnknownActivity");
        compare(m.show({ id: "x", priority: "urgent" }, F.ALICE), "");
        compare(m.lastError, "InvalidArgument");
        verify(m.lastErrorMessage.indexOf("priority") >= 0);
        compare(m.update("app.copy", { title: "x" }, F.BOB), false);
        compare(m.lastError, "NotOwner");
        verify(m.end("app.copy", {}, F.ALICE));
        compare(m.lastError, "");
        compare(m.state().view, "idle");
        const gen = m.show({ title: "generated" }, F.ALICE);
        verify(/^a-\d+$/.test(gen));
        const fl = m.flash({ title: "Copied" }, F.ALICE);
        verify(fl !== "");
        compare(m.list(F.ALICE).length, 2);
        compare(m.list(F.BOB).length, 0);
    }

    function test_closed_signal_per_listener() {
        const m = make();
        const closed = watch(m, "closed");
        m.show({ id: "x", token: F.TOKEN }, F.ALICE);
        verify(m.update("x", { token: F.TOKEN }, F.BOB));
        verify(m.end("x", { token: F.TOKEN }, F.CAROL));
        compare(closed.count, 3);                              // creator + two token holders
        const callers = [];
        for (let i = 0; i < closed.count; i++) {
            compare(closed.signalArguments[i][0], "x");
            compare(closed.signalArguments[i][1], "ended");
            callers.push(closed.signalArguments[i][2]);
        }
        compare(callers.sort().join(","), [F.ALICE, F.BOB, F.CAROL].sort().join(","));
    }

    // One timer armed to the nearest deadline; nothing armed at rest.
    function test_single_timer_nearest_deadline() {
        const m = make();
        compare(m.armedAt, 0);
        m.show({ id: "a", timeout: 30 }, F.ALICE);
        compare(m.armedAt, F.T0 + 30000);
        m.show({ id: "b", staleAfter: 10 }, F.ALICE);
        compare(m.armedAt, F.T0 + 10000);
        const id = m.flash({ title: "x" }, F.ALICE);
        compare(m.armedAt, F.T0 + 2500);
        const closed = watch(m, "closed");
        fakeNow = F.T0 + 2500;
        m.advance();
        compare(closed.count, 1);
        compare(closed.signalArguments[0][0], id);
        compare(closed.signalArguments[0][1], "expired");
        compare(m.armedAt, F.T0 + 10000);
        m.end("a", {}, F.ALICE);
        m.end("b", {}, F.ALICE);
        compare(m.armedAt, 0);
    }

    // The real Timer fires (system clock).
    function test_timer_fires() {
        const m = createTemporaryObject(modelComponent, tc, { measure: F.measure, tokens: T.defaultTokens("classic") });
        const closed = watch(m, "closed");
        const id = m.flash({ title: "quick", duration: 0.5 }, F.ALICE);
        verify(id !== "");
        closed.wait(3000);
        compare(closed.signalArguments[0][1], "expired");
        compare(m.state().view, "idle");
        compare(m.armedAt, 0);
    }

    // A change that does not alter what is drawn produces no new presentation.
    function test_presentation_replaced_only_on_change() {
        const m = make();
        m.show({ id: "a", title: "Same" }, F.ALICE);
        const before = m.presentation;
        let changes = 0;
        const conn = function () { changes++; };
        m.presentationChanged.connect(conn);
        verify(m.update("a", { title: "Same" }, F.ALICE));    // nothing visible changed
        verify(m.presentation === before);
        compare(changes, 0);
        verify(m.update("a", { title: "Other" }, F.ALICE));
        verify(m.presentation !== before);
        compare(changes, 1);
        m.presentationChanged.disconnect(conn);
    }

    function test_state_changed_only_on_change() {
        const m = make();
        const st = watch(m, "stateChanged");
        m.show({ id: "a" }, F.ALICE);
        compare(st.count, 1);
        compare(st.signalArguments[0][0].view, "compact");
        m.update("a", { title: "t" }, F.ALICE);
        compare(st.count, 1);
        m.show({ id: "b" }, F.BOB);
        compare(st.count, 2);
        compare(st.signalArguments[1][0].secondary[0], "b");
    }

    // Countdown text changes once per second while visible; displayNow follows.
    function test_display_ticks() {
        const m = make();
        m.show({ id: "t", kind: "timer", countdown: F.T0 + 90500 }, F.ALICE);
        compare(m.armedAt, F.T0 + 500);                       // next whole second of the countdown
        fakeNow = F.T0 + 500;
        m.advance();
        compare(m.displayNow, F.T0 + 500);
        compare(m.armedAt, F.T0 + 1500);
        m.handleUser({ type: "menu", item: "pause" });
        compare(m.state().view, "hidden");
        compare(m.armedAt, F.T0 + 90500);                     // the timer's end, no display ticks
    }

    function test_user_events_and_action_signal() {
        const m = make();
        const actions = watch(m, "actionInvoked");
        m.show({ id: "q", title: "Allow?", actions: [{ id: "allow", label: "Allow" }] }, F.ALICE);
        m.handleUser({ type: "click", button: "left", target: "pill" });
        compare(m.state().pinned, true);
        compare(m.presentation.keyboard, "onDemand");
        m.handleUser({ type: "action", id: "q", actionId: "allow" });
        compare(actions.count, 1);
        compare(actions.signalArguments[0][0], "q");
        compare(actions.signalArguments[0][1], "allow");
        compare(actions.signalArguments[0][2], F.ALICE);
        const settings = watch(m, "settingsRequested");
        m.handleUser({ type: "menu", item: "settings" });
        compare(settings.count, 1);
        m.handleUser({ type: "nonsense" });
        m.handleUser(null);
        compare(m.state().pinned, true);
    }

    // dismissAll(force) through the wrapper: one closed signal per activity and listener.
    function test_dismiss_all() {
        const m = make();
        const closed = watch(m, "closed");
        m.show({ id: "a" }, F.ALICE);
        m.show({ id: "b" }, F.BOB);
        m.show({ id: "c", priority: "critical" }, F.BOB);
        compare(m.presentation.dismissAll.kept, 1);
        compare(m.dismissAll(), 2);
        compare(closed.count, 2);
        compare(closed.signalArguments[0][0] + ":" + closed.signalArguments[0][1] + ":" + closed.signalArguments[0][2],
                "a:dismissed:" + F.ALICE);
        compare(closed.signalArguments[1][0] + ":" + closed.signalArguments[1][2], "b:" + F.BOB);
        compare(m.activityCount, 1);
        compare(m.dismissAll(true), 1);
        compare(closed.signalArguments[2][0] + ":" + closed.signalArguments[2][1], "c:dismissed");
        compare(m.activityCount, 0);
        compare(m.dismissAll(true), 0);
        compare(m.lastError, "");
    }

    function test_hover_peek_through_the_timer() {
        const m = make();
        m.show({ id: "a" }, F.ALICE);
        m.handleUser({ type: "hover", target: "pill" });
        compare(m.armedAt, F.T0 + 400);
        fakeNow = F.T0 + 400;
        m.advance();
        compare(m.presentation.expandMode, "peek");
        m.handleUser({ type: "leave" });
        compare(m.armedAt, F.T0 + 560);
        fakeNow = F.T0 + 560;
        m.advance();
        compare(m.state().view, "compact");
    }

    function test_settings_and_environment() {
        const m = make();
        const closed = watch(m, "closed");
        m.show({ id: "ext" }, F.ALICE);
        const s = S.defaultSettings();
        s.api.enabled = false;
        m.settings = s;
        compare(closed.count, 1);
        compare(closed.signalArguments[0][1], "rejected");
        compare(m.show({ id: "y" }, F.ALICE), "");
        compare(m.lastError, "Disabled");
        m.environment = { fullscreen: true };
        compare(m.state().view, "hidden");
        m.environment = { fullscreen: false, screenWidth: 300 };
        m.show({ id: "eyot.x", title: "built-in" }, "builtin:test");
        m.handleUser({ type: "click", button: "left", target: "pill" });
        compare(m.presentation.main.width, 278);              // 300 − 2·11, even
    }

    function test_disconnect_and_wheel_signal() {
        const m = make();
        const closed = watch(m, "closed");
        m.show({ id: "b", bound: true, token: F.TOKEN }, F.ALICE);
        m.update("b", { token: F.TOKEN }, F.BOB);
        m.disconnect(F.ALICE);
        compare(closed.count, 1);
        compare(closed.signalArguments[0][1], "disconnected");
        compare(closed.signalArguments[0][2], F.BOB);
        const wheel = watch(m, "wheelRequested");
        m.show({ id: "eyot.media", kind: "media", playing: true }, F.MEDIA);
        m.handleUser({ type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 } });
        compare(wheel.count, 1);
        compare(wheel.signalArguments[0][1], 1);
        compare(wheel.signalArguments[0][2], F.MEDIA);
    }

    function test_path_checker_and_ignored_keys() {
        const m = make({ pathChecker: function (path) { return path === "/srv/ok.png" ? "/srv/ok.png" : ""; } });
        verify(m.show({ id: "a", image: "/srv/ok.png" }, F.ALICE) !== "");
        compare(m.show({ id: "b", image: "/srv/missing.png" }, F.ALICE), "");
        compare(m.lastError, "InvalidArgument");
        const ig = watch(m, "ignoredKeys");
        m.show({ id: "c", shiny: true }, F.ALICE);
        compare(ig.count, 1);
        compare(ig.signalArguments[0][0][0], "shiny");
    }

    function test_capabilities() {
        const c = make().capabilities();
        compare(c.apiVersion, 1);
        compare(c.maxActions, 3);
        verify(c.kinds.indexOf("timer") >= 0 && c.kinds.indexOf("hud") >= 0);
        compare(c.contentTypes.join(","), "text,icon,image,progress,ring,countdown,glyph,none");
    }

    function test_pause_restore() {
        const m = make();
        m.setPaused(F.T0 + 60000);
        compare(m.pausedUntil, F.T0 + 60000);
        compare(m.state().paused, true);
        compare(m.armedAt, F.T0 + 60000);
        fakeNow = F.T0 + 60000;
        m.advance();
        compare(m.state().paused, false);
        compare(m.pausedUntil, 0);
    }

    // The default measure uses FontMetrics with the token fonts.
    function test_font_metrics_measure() {
        const m = createTemporaryObject(modelComponent, tc, { clock: function () { return tc.fakeNow; },
                                                              tokens: T.defaultTokens("classic") });
        m.show({ id: "a", title: "A fairly long title for measuring" }, F.ALICE);
        const w = m.presentation.main.width;
        verify(w > 136 && w <= 360);
        compare(w % 2, 0);
    }

    // Three-part idle: the clock text comes from the model's clock.
    function test_three_part_clock_text() {
        const m = make({ tokens: T.defaultTokens("three-part") });
        compare(m.presentation.view, "idle");
        compare(m.presentation.idleMode, "threePart");
        compare(m.presentation.clock.timeText, Qt.formatDateTime(new Date(F.T0), "hh:mm"));
        verify(m.armedAt > F.T0);                             // the next date change only
        verify(m.armedAt <= F.T0 + 24 * 3600000 + 3600000);
    }
}
