// SPDX-License-Identifier: GPL-3.0-or-later
//
// Importance queue and lifecycle.

import QtQuick
import QtTest

import "../../qml/logic/queue.mjs" as Q
import "fixtures.mjs" as F

TestCase {
    name: "Queue"

    readonly property real t0: F.T0

    // ---- helpers ----------------------------------------------------------------------------
    function c(dt, extra) {
        return F.ctx(t0 + (dt || 0), extra);
    }

    function show(st, props, caller, dt, extra) {
        return F.ok(Q.show(st, props, caller || F.ALICE, c(dt, extra)));
    }

    function flash(st, props, caller, dt, extra) {
        return F.ok(Q.flash(st, props, caller || F.ALICE, c(dt, extra)));
    }

    function advance(st, dt, extra) {
        return Q.advance(st, c(dt, extra));
    }

    function rec(st, id) {
        return Q.find(st, id);
    }

    function place(st, dt, extra) {
        const p = Q.placement(st, c(dt, extra));
        return {
            primary: p.primary ? p.primary.id : "",
            secondaries: p.secondaries.map(function (r) { return r.id; }).join(","),
            overflow: p.overflow
        };
    }

    // ---- lifecycle ------------------------------------------------------------
    function test_M1_show_creates_then_replaces_completely() {
        let r = show(F.createState(), { id: "app.job", title: "Copy", subtitle: "3 files", progress: 0.2 });
        compare(r.result, "app.job");
        compare(rec(r.state, "app.job").state, "active");
        r = show(r.state, { id: "app.job", title: "Copy 2" }, F.ALICE, 5000);
        const x = rec(r.state, "app.job");
        compare(x.title, "Copy 2");
        compare(x.subtitle, "");                      // absent keys return to their defaults
        compare(x.progress, -1);
        compare(x.created, t0);                       // created is kept
        compare(x.updated, t0 + 5000);
        compare(F.closedOf(r.effects).length, 0);     // no ActivityClosed on replace
    }

    function test_M1_generated_ids() {
        let r = show(F.createState(), { title: "a" });
        compare(r.result, "a-1");
        r = show(r.state, { id: "", title: "b" });
        compare(r.result, "a-2");
        r = show(r.state, { title: "c" }, F.MEDIA);
        verify(r.result.indexOf("eyot.") === 0);
    }

    function test_M5_S11_reserved_prefix() {
        const r = Q.show(F.createState(), { id: "eyot.media", title: "x" }, F.ALICE, c());
        compare(r.error, "InvalidArgument");
        verify(show(F.createState(), { id: "eyot.media", title: "x" }, F.MEDIA).result === "eyot.media");
        const s = show(F.createState(), { id: "eyot.media", title: "x" }, F.MEDIA).state;
        compare(Q.update(s, "eyot.media", { title: "hijack" }, F.ALICE, c()).error, "NotOwner");
        compare(Q.show(F.createState(), { id: "bad id" }, F.ALICE, c()).error, "InvalidArgument");
    }

    function test_M2_update_merges_and_refreshes() {
        let s = show(F.createState(), { id: "x", title: "A", subtitle: "B", staleAfter: 5, ttl: 100 }).state;
        s = advance(s, 6000).state;
        compare(rec(s, "x").state, "stale");
        const r = F.ok(Q.update(s, "x", { title: "A2" }, F.ALICE, c(7000)));
        const x = rec(r.state, "x");
        compare(x.title, "A2");
        compare(x.subtitle, "B");
        compare(x.state, "active");                   // stale → active
        compare(x.updated, t0 + 7000);
        // ttl is never extended by updates.
        compare(advance(r.state, 100000).effects.length, 1);
        compare(F.closedOf(advance(r.state, 100000).effects)[0], "x:expired");
    }

    function test_M6_update_unknown_or_ended() {
        let s = show(F.createState(), { id: "x", dismissAfterEnd: 10 }).state;
        compare(Q.update(s, "nope", { title: "a" }, F.ALICE, c()).error, "UnknownActivity");
        s = F.ok(Q.end(s, "x", {}, F.ALICE, c())).state;
        compare(rec(s, "x").state, "ended");
        compare(Q.update(s, "x", { title: "a" }, F.ALICE, c()).error, "UnknownActivity");
        // End is idempotent.
        const again = F.ok(Q.end(s, "x", {}, F.ALICE, c(1000)));
        compare(again.effects.length, 0);
        compare(rec(again.state, "x").dismissAt, t0 + 10000);
        compare(Q.end(s, "nope", {}, F.ALICE, c()).error, "UnknownActivity");
    }

    function test_M7_end_final_status_and_dismiss_window() {
        let s = show(F.createState(), { id: "b", title: "Build", progress: 0.5 }).state;
        const r = F.ok(Q.end(s, "b", { status: "success", dismissAfter: 4, final: { title: "Built", progress: 1 } },
                             F.ALICE, c(1000)));
        compare(r.effects.length, 0);                  // closed only when it leaves
        const x = rec(r.state, "b");
        compare(x.state, "ended");
        compare(x.endStatus, "success");
        compare(x.title, "Built");
        compare(x.progress, 1);
        compare(advance(r.state, 4999).effects.length, 0);
        compare(F.closedOf(advance(r.state, 5000).effects)[0], "b:ended");
        // dismissAfter 0 → removed at once with "ended".
        const now = F.ok(Q.end(s, "b", { dismissAfter: 0 }, F.ALICE, c()));
        compare(F.closedOf(now.effects)[0], "b:ended");
        compare(rec(now.state, "b"), null);
    }

    function test_end_uses_dismissAfterEnd() {
        let s = show(F.createState(), { id: "b", dismissAfterEnd: 3 }).state;
        s = F.ok(Q.end(s, "b", {}, F.ALICE, c())).state;
        compare(rec(s, "b").dismissAt, t0 + 3000);
        // A user dismissal during the window closes it with "ended".
        compare(F.closedOf(Q.dismiss(s, "b", c(1000)).effects)[0], "b:ended");
    }

    function test_show_on_ended_id_is_replaced() {
        let s = show(F.createState(), { id: "x", title: "old", dismissAfterEnd: 30 }).state;
        s = F.ok(Q.end(s, "x", {}, F.ALICE, c())).state;
        const r = show(s, { id: "x", title: "new" }, F.ALICE, 2000);
        compare(F.closedOf(r.effects)[0], "x:replaced");
        const x = rec(r.state, "x");
        compare(x.state, "active");
        compare(x.title, "new");
        compare(x.created, t0 + 2000);                 // a new activity
    }

    function test_timeout_is_an_inactivity_lease() {
        let s = show(F.createState(), { id: "x", timeout: 10 }).state;
        s = F.ok(Q.update(s, "x", { title: "tick" }, F.ALICE, c(5000))).state;
        compare(advance(s, 14000).effects.length, 0);
        compare(F.closedOf(advance(s, 15000).effects)[0], "x:expired");
    }

    function test_sticky_ignores_timeout_but_not_ttl() {
        const s = show(F.createState(), { id: "x", sticky: true, timeout: 10, ttl: 100 }).state;
        compare(advance(s, 60000).effects.length, 0);
        compare(F.closedOf(advance(s, 100000).effects)[0], "x:expired");
    }

    function test_ttl_default_eight_hours() {
        const s = show(F.createState(), { id: "x" }).state;
        compare(advance(s, 8 * 3600 * 1000 - 1).effects.length, 0);
        compare(F.closedOf(advance(s, 8 * 3600 * 1000).effects)[0], "x:expired");
    }

    // A rejected call changes nothing (the same state object comes back, no effects).
    function test_S6_rejected_call_changes_nothing() {
        const s = show(F.createState(), { id: "x", title: "keep", token: F.TOKEN }).state;
        const calls = [
            Q.show(s, { id: "y", priority: "loud" }, F.ALICE, c()),
            Q.show(s, { id: "x", title: "steal" }, F.BOB, c()),
            Q.update(s, "x", { title: "bad", countup: 5, countdown: 6 }, F.ALICE, c()),
            Q.update(s, "x", { title: "steal", token: "not-the-token-0000" }, F.BOB, c()),
            Q.end(s, "x", { status: "maybe" }, F.ALICE, c()),
            Q.flash(s, { title: 5 }, F.ALICE, c())
        ];
        for (let i = 0; i < calls.length; i++) {
            verify(calls[i].error !== undefined, "call " + i + " should fail");
            verify(calls[i].state === s, "call " + i + " changed the state");
            compare(calls[i].effects.length, 0);
        }
        compare(rec(s, "x").title, "keep");
        compare(rec(s, "x").listeners.length, 1);
    }

    // ---- ownership and tokens ----------------------------------------------------------
    function test_9_7_not_owner_without_token() {
        const s = show(F.createState(), { id: "x", title: "a" }).state;
        compare(Q.update(s, "x", { title: "b" }, F.BOB, c()).error, "NotOwner");
        compare(Q.end(s, "x", {}, F.BOB, c()).error, "NotOwner");
        compare(Q.show(s, { id: "x", title: "b" }, F.BOB, c()).error, "NotOwner");
    }

    function test_9_7_token_registers_listeners() {
        let s = show(F.createState(), { id: "x", title: "a", token: F.TOKEN }).state;
        compare(Q.update(s, "x", { title: "b", token: "wrong-token-0123456" }, F.BOB, c()).error, "NotOwner");
        // Bob claims with the token only: nothing changes, Bob becomes a listener.
        let r = F.ok(Q.update(s, "x", { token: F.TOKEN }, F.BOB, c(1000)));
        compare(rec(r.state, "x").updated, t0);
        compare(rec(r.state, "x").listeners.join(","), F.ALICE + "," + F.BOB);
        // Carol updates with the token.
        r = F.ok(Q.update(r.state, "x", { title: "c", token: F.TOKEN }, F.CAROL, c(2000)));
        compare(rec(r.state, "x").title, "c");
        compare(rec(r.state, "x").token, F.TOKEN);            // never replaced
        // ActivityClosed goes to the creator and every listener.
        const e = F.ok(Q.end(r.state, "x", { token: F.TOKEN }, F.BOB, c(3000))).effects[0];
        compare(e.reason, "ended");
        compare(e.listeners.join(","), [F.ALICE, F.BOB, F.CAROL].join(","));
        // List shows the activity to listeners, never the token.
        const listed = Q.list(r.state, F.BOB, c());
        compare(listed.length, 1);
        verify(listed[0].token === undefined);
        compare(Q.list(r.state, ":1.99", c()).length, 0);
    }

    function test_9_7_replacing_show_with_token_keeps_owner() {
        let s = show(F.createState(), { id: "x", title: "a", token: F.TOKEN }).state;
        const r = show(s, { id: "x", title: "b", token: F.TOKEN }, F.BOB, 1000);
        const x = rec(r.state, "x");
        compare(x.owner, F.ALICE);
        compare(x.title, "b");
        verify(x.listeners.indexOf(F.BOB) >= 0);
    }

    // ---- rank and placement -----------------------------------------------------------
    function test_Q2_rank_order() {
        let s = F.createState();
        s = show(s, { id: "old-normal", kind: "generic" }, F.ALICE, 0).state;
        s = show(s, { id: "new-normal", kind: "generic" }, F.ALICE, 10).state;
        s = show(s, { id: "relevant", kind: "generic", relevance: 1 }, F.ALICE, 20).state;
        s = show(s, { id: "call", kind: "call" }, F.ALICE, 30).state;
        s = show(s, { id: "high", priority: "high" }, F.BOB, 40).state;
        s = show(s, { id: "low", priority: "low", kind: "call" }, F.BOB, 50).state;
        const order = Q.candidates(s, c(100)).map(function (r) { return r.id; }).join(",");
        compare(order, "high,relevant,call,old-normal,new-normal,low");
    }

    function test_Q2_user_kind_order() {
        let s = F.createState();
        s = show(s, { id: "m", kind: "media" }, F.ALICE, 0).state;
        s = show(s, { id: "t", kind: "timer" }, F.ALICE, 10).state;
        compare(Q.candidates(s, c(20))[0].id, "t");
        const custom = { settings: { priorities: { kindOrder: ["media", "timer"] } } };
        compare(Q.candidates(s, c(20, custom))[0].id, "m");
    }

    function test_Q4_Q5_Q6_placement() {
        let s = F.createState();
        compare(place(s).primary, "");
        s = show(s, { id: "a", priority: "high" }, F.ALICE, 0).state;
        s = show(s, { id: "b" }, F.ALICE, 10).state;
        s = show(s, { id: "c" }, F.ALICE, 20).state;
        s = show(s, { id: "d", priority: "low" }, F.ALICE, 30).state;
        let p = place(s, 40);
        compare(p.primary, "a");
        compare(p.secondaries, "b");
        compare(p.overflow, 2);
        p = place(s, 40, { settings: { queue: { maxCircles: 2 } } });
        compare(p.secondaries, "b,c");
        compare(p.overflow, 1);
        p = place(s, 40, { settings: { queue: { maxCircles: 7 } } });   // clamped to 2
        compare(p.secondaries, "b,c");
    }

    function test_Q5_keep_playing_media_visible() {
        let s = F.createState();
        s = show(s, { id: "a", priority: "high" }, F.ALICE, 0).state;
        s = show(s, { id: "b", priority: "high" }, F.ALICE, 10).state;
        s = show(s, { id: "eyot.media", kind: "media", playing: true }, F.MEDIA, 20).state;
        compare(place(s, 30).secondaries, "eyot.media");
        compare(place(s, 30, { settings: { queue: { keepMediaVisible: false } } }).secondaries, "b");
        s = F.ok(Q.update(s, "eyot.media", { playing: false }, F.MEDIA, c(40))).state;
        compare(place(s, 50).secondaries, "b");          // paused media is not pinned
    }

    function test_Q7_chosen_primary() {
        let s = F.createState();
        s = show(s, { id: "a" }, F.ALICE, 0).state;
        s = show(s, { id: "b" }, F.ALICE, 10).state;
        s = Q.choose(s, "b", c(20)).state;                 // circle click
        compare(place(s, 30).primary, "b");
        compare(place(s, 30).secondaries, "a");
        // A new higher-ranked but non-critical activity goes to the circle.
        s = show(s, { id: "h", priority: "high" }, F.BOB, 40).state;
        compare(place(s, 50).primary, "b");
        compare(place(s, 50).secondaries, "h");
        // A critical one takes the pill even from the chosen primary.
        s = show(s, { id: "crit", priority: "critical" }, F.BOB, 60).state;
        compare(place(s, 70).primary, "crit");
        s = F.ok(Q.end(s, "crit", {}, F.BOB, c(80))).state;
        compare(place(s, 90).primary, "b");
        // Cleared when it is removed.
        s = F.ok(Q.end(s, "b", {}, F.ALICE, c(100))).state;
        compare(s.chosen, "");
        compare(place(s, 110).primary, "h");
    }

    function test_cycle_and_swap() {
        let s = F.createState();
        s = show(s, { id: "a" }, F.ALICE, 0).state;
        s = show(s, { id: "b" }, F.ALICE, 10).state;
        s = show(s, { id: "c" }, F.ALICE, 20).state;
        s = Q.cycle(s, 1, c(30)).state;
        compare(place(s, 30).primary, "b");
        s = Q.cycle(s, 1, c(40)).state;
        compare(place(s, 40).primary, "c");
        s = Q.cycle(s, 1, c(50)).state;
        compare(place(s, 50).primary, "a");
        s = Q.cycle(s, -1, c(60)).state;
        compare(place(s, 60).primary, "c");
        s = Q.swap(s, c(70)).state;
        compare(place(s, 70).primary, "a");
    }

    function test_Q3_pause_and_fullscreen_filter() {
        let s = F.createState();
        s = show(s, { id: "n" }, F.ALICE, 0).state;
        s = show(s, { id: "call", kind: "call" }, F.ALICE, 10).state;
        s = show(s, { id: "crit", priority: "critical", kind: "generic" }, F.ALICE, 20).state;
        const fs = { env: { fullscreen: true } };
        compare(Q.candidates(s, c(30, fs)).map(function (r) { return r.id; }).join(","), "crit,call");
        const showAll = { env: { fullscreen: true }, settings: { fullscreen: { showOver: ["generic"] } } };
        compare(Q.candidates(s, c(30, showAll)).map(function (r) { return r.id; }).join(","), "crit,n");
        s = Q.setPaused(s, t0 + 3600000, c(40)).state;
        compare(Q.candidates(s, c(50)).map(function (r) { return r.id; }).join(","), "crit");
        verify(Q.isPaused(s, t0 + 50));
        s = advance(s, 3600000).state;
        compare(s.pausedUntil, 0);                     // The pause ends after 1 h
        compare(Q.candidates(s, c(3600001)).length, 3);
    }

    // ---- transients ------------------------------------------------------------------
    function test_Q8_flash_shown_at_once() {
        const r = flash(F.createState(), { title: "Copied" });
        compare(r.state.shown.id, r.result);
        compare(r.state.shown.expiresAt, t0 + 2500);       // Default flash duration
        const d = flash(F.createState(), { title: "Copied", duration: 4 });
        compare(d.state.shown.expiresAt, t0 + 4000);
    }

    function test_Q8_waits_while_card_open_but_hud_shows() {
        const open = { ui: { cardOpen: true } };
        let r = flash(F.createState(), { title: "Copied" }, F.ALICE, 0, open);
        compare(r.state.shown, null);
        compare(r.state.waiting.length, 1);
        const h = flash(r.state, { kind: "hud", progress: 0.4, mergeKey: "hud.volume" }, F.OSD, 10, open);
        compare(h.state.shown.id, h.result);                // built-in HUD: drawn in place
        compare(h.state.shown.expiresAt, t0 + 10 + 1500);   // HUD 1.5 s
        // When the card closes and the HUD leaves, the waiting flash is shown.
        const later = advance(h.state, 1510);
        compare(later.state.shown.id, r.result);
    }

    function test_Q8_critical_primary_blocks_flash() {
        let s = show(F.createState(), { id: "crit", priority: "critical" }).state;
        let r = flash(s, { title: "Copied" }, F.BOB, 10);
        compare(r.state.shown, null);
        r = flash(r.state, { kind: "hud", progress: 0.5 }, F.OSD, 20);
        compare(r.state.shown.kind, "hud");                 // HUDs are exempt (in place)
        // After the critical activity ends, the flash shows.
        s = F.ok(Q.end(r.state, "crit", {}, F.ALICE, c(30))).state;
        s = advance(s, 1600).state;
        compare(s.shown.title, "Copied");
    }

    function test_Q10_freeze_and_resume() {
        let s = flash(F.createState(), { title: "x" }).state;
        s = Q.freezeShown(s, c(1000)).state;
        compare(s.shown.frozenRemaining, 1500);
        compare(advance(s, 60000).effects.length, 0);       // frozen while hovered
        s = Q.resumeShown(s, c(60000)).state;
        compare(s.shown.expiresAt, t0 + 61500);
        // Resumes with at least 1 s.
        let s2 = flash(F.createState(), { title: "y" }).state;
        s2 = Q.freezeShown(s2, c(2400)).state;
        s2 = Q.resumeShown(s2, c(5000)).state;
        compare(s2.shown.expiresAt, t0 + 6000);
        compare(F.closedOf(advance(s2, 6000).effects)[0], s2.shown.id + ":expired");
    }

    function test_Q10_pointer_inside_freezes_new_transient() {
        const r = flash(F.createState(), { title: "x" }, F.ALICE, 0, { ui: { pointerInside: true } });
        compare(r.state.shown.expiresAt, 0);
        compare(r.state.shown.frozenRemaining, 2500);
    }

    function test_Q10_expandable_transient_stays_while_expanded() {
        let s = flash(F.createState(), { kind: "notification", title: "Mail", expandable: true,
                                         actions: [{ id: "reply", label: "Reply" }] }, "builtin:notifications").state;
        verify(s.shown.expandable);
        compare(s.shown.actions.length, 1);
        s = Q.holdShown(s, true, c(500)).state;
        compare(advance(s, 30000).effects.length, 0);
        s = Q.holdShown(s, false, c(30000)).state;
        compare(s.shown.expiresAt, t0 + 31000);             // leaves 1 s after the card closes
        // Client transients are never expandable.
        const cl = flash(F.createState(), { title: "x", expandable: true }).state;
        verify(!cl.shown.expandable);
    }

    function test_Q11_merge_by_key() {
        let r = flash(F.createState(), { kind: "hud", progress: 0.3, mergeKey: "hud.volume" }, F.OSD, 0);
        const id = r.result;
        r = flash(r.state, { kind: "hud", progress: 0.35, mergeKey: "hud.volume" }, F.OSD, 1000);
        compare(r.result, id);
        compare(r.state.shown.progress, 0.35);
        compare(r.state.shown.expiresAt, t0 + 2500);        // restarted
        compare(r.effects.length, 0);
        // Same key from another owner is not a merge (same kind → replacement).
        const other = flash(r.state, { kind: "hud", progress: 0.9, mergeKey: "hud.volume" }, F.BOB, 1100);
        verify(other.result !== id);
        compare(F.closedOf(other.effects)[0], id + ":replaced");
    }

    function test_A15_nudge_at_limit() {
        let r = flash(F.createState(), { kind: "hud", progress: 1, mergeKey: "hud.volume" }, F.OSD, 0);
        compare(r.state.shown.nudge, 0);
        r = flash(r.state, { kind: "hud", progress: 1, mergeKey: "hud.volume" }, F.OSD, 100);
        compare(r.state.shown.nudge, 1);
        r = flash(r.state, { kind: "hud", progress: 0.95, mergeKey: "hud.volume" }, F.OSD, 200);
        compare(r.state.shown.nudge, 1);
    }

    function test_Q11_same_kind_replaces_at_once() {
        let r = flash(F.createState(), { kind: "hud", progress: 0.3, mergeKey: "hud.volume" }, F.OSD, 0);
        const first = r.result;
        r = flash(r.state, { kind: "hud", progress: 0.8, mergeKey: "hud.brightness" }, F.OSD, 300);
        compare(F.closedOf(r.effects)[0], first + ":replaced");
        compare(r.state.shown.mergeKey, "hud.brightness");
    }

    function test_Q12_different_kind_waits_newest_first() {
        let r = flash(F.createState(), { kind: "status", title: "DND on" }, F.ALICE, 0);
        const a = flash(r.state, { kind: "generic", title: "first" }, F.BOB, 100);
        const b = flash(a.state, { kind: "generic", title: "second" }, F.BOB, 200);
        compare(b.state.waiting.length, 2);
        const s = advance(b.state, 2500);
        compare(F.closedOf(s.effects)[0], r.result + ":expired");
        compare(s.state.shown.title, "second");              // newest on ties
    }

    function test_Q12_ranked_waiting_and_wait_limit() {
        let r = flash(F.createState(), { kind: "status", title: "A", duration: 10 }, F.ALICE, 0);
        const low = flash(r.state, { kind: "generic", title: "low", priority: "low" }, F.BOB, 100);
        const high = flash(low.state, { kind: "generic", title: "high", priority: "high" }, F.BOB, 50 + 100);
        // When the shown one leaves in time, the waiting ones are still there.
        const inTime = advance(high.state, 10000);
        compare(inTime.state.shown.title, "high");
        // A jump past every deadline: waiting more than 10 s → dropped (expired).
        const s = advance(high.state, 10200);
        const closed = F.closedOf(s.effects);
        verify(closed.indexOf(low.result + ":expired") >= 0);
        verify(closed.indexOf(high.result + ":expired") >= 0);
        compare(s.state.shown, null);
        // Before the wait limit, the higher-ranked one goes first.
        const s2 = advance(Q.end(high.state, r.result, {}, F.ALICE, c(200)).state, 200);
        compare(s2.state.shown.title, "high");
    }

    function test_Q12_waiting_limit_16() {
        let s = flash(F.createState(), { kind: "status", title: "on screen", duration: 10 }).state;
        let firstLow = "";
        for (let i = 0; i < 16; i++) {
            const r = flash(s, { kind: "generic", title: "w" + i, priority: "low" }, F.BOB, 10 + i);
            if (i === 0) firstLow = r.result;
            s = r.state;
        }
        compare(s.waiting.length, 16);
        // A newcomer that outranks the lowest waiting one drops it (evicted)...
        const r = flash(s, { kind: "generic", title: "normal" }, F.BOB, 100);
        compare(F.closedOf(r.effects)[0], firstLow + ":evicted");
        compare(r.state.waiting.length, 16);
        // ...one that does not is refused.
        let full = r.state;
        for (let i = 0; i < 16; i++)
            full = flash(full, { kind: "generic", title: "h" + i, priority: "high" }, F.CAROL, 200 + i).state;
        compare(Q.flash(full, { kind: "generic", title: "x", priority: "low" }, F.BOB, c(300)).error, "LimitReached");
    }

    function test_Q13_critical_preempts_and_requeues() {
        let s = flash(F.createState(), { title: "long", duration: 5 }).state;
        const id = s.shown.id;
        s = show(s, { id: "call", kind: "call", priority: "critical" }, F.BOB, 1000).state;
        compare(s.shown, null);
        compare(s.waiting.length, 1);
        compare(s.waiting[0].remaining, 4000);
        s = F.ok(Q.end(s, "call", {}, F.BOB, c(2000))).state;
        compare(s.shown.id, id);
        compare(s.shown.expiresAt, t0 + 6000);               // continues with its remaining time
        // Less than 0.5 s left → dropped.
        let s2 = flash(F.createState(), { title: "short", duration: 1 }).state;
        const r = show(s2, { id: "call", priority: "critical" }, F.BOB, 700);
        compare(F.closedOf(r.effects)[0], s2.shown.id + ":expired");
        compare(r.state.waiting.length, 0);
    }

    function test_transient_update_and_end() {
        let r = flash(F.createState(), { title: "Uploading", progress: 0.1, kind: "progress" });
        const id = r.result;
        let s = F.ok(Q.update(r.state, id, { progress: 0.5 }, F.ALICE, c(1000))).state;
        compare(s.shown.progress, 0.5);
        compare(s.shown.expiresAt, t0 + 3500);
        compare(Q.update(s, id, { progress: 0.6 }, F.BOB, c(1100)).error, "NotOwner");
        compare(Q.update(s, id, { progress: "x" }, F.ALICE, c(1100)).error, "InvalidArgument");
        const e = F.ok(Q.end(s, id, {}, F.ALICE, c(1200)));
        compare(F.closedOf(e.effects)[0], id + ":ended");
        compare(e.state.shown, null);
        // The transient appears in its owner's list.
        compare(Q.list(s, F.ALICE, c())[0].id, id);
    }

    function test_show_refuses_transient_id() {
        const r = flash(F.createState(), { title: "x" });
        compare(Q.show(r.state, { id: r.result, title: "y" }, F.ALICE, c()).error, "InvalidArgument");
    }

    // ---- alert --------------------------------------------------------------------------
    function test_Q14_alert_rate_limit_dnd_pause() {
        let r = show(F.createState(), { id: "x", alert: true });
        compare(r.effects.filter(function (e) { return e.type === "alert"; }).length, 1);
        r = F.ok(Q.update(r.state, "x", { alert: true }, F.ALICE, c(5000)));
        compare(r.effects.length, 0);                        // once per 10 s
        r = F.ok(Q.update(r.state, "x", { alert: true }, F.ALICE, c(10000)));
        compare(r.effects[0].type, "alert");
        const dnd = { env: { dnd: true } };
        let d = F.ok(Q.show(F.createState(), { id: "y", alert: true }, F.ALICE, c(0, dnd)));
        compare(d.effects.length, 0);
        d = F.ok(Q.show(d.state, { id: "z", alert: true, priority: "critical" }, F.ALICE, c(0, dnd)));
        compare(d.effects[0].type, "alert");
        let p = Q.setPaused(F.createState(), t0 + 3600000, c()).state;
        compare(F.ok(Q.show(p, { id: "y", alert: true }, F.ALICE, c(10))).effects.length, 0);
        compare(F.ok(Q.show(p, { id: "y", alert: true, priority: "critical" }, F.ALICE, c(10))).effects[0].type, "alert");
    }

    // ---- limits and eviction ------------------------------------------------------------
    function test_Q17_per_owner_limit() {
        let s = F.createState();
        for (let i = 0; i < 8; i++) s = show(s, { id: "a" + i }, F.ALICE, i).state;
        compare(Q.show(s, { id: "a8" }, F.ALICE, c(10)).error, "LimitReached");
        verify(Q.show(s, { id: "b0" }, F.BOB, c(10)).error === undefined);
        // Replacing an existing one is not a new activity.
        verify(Q.show(s, { id: "a3", title: "again" }, F.ALICE, c(10)).error === undefined);
        // Built-in sources are not limited per owner.
        let b = F.createState();
        for (let i = 0; i < 12; i++) b = show(b, { id: "eyot.job" + i }, "builtin:jobs", i).state;
        compare(b.ongoing.length, 12);
    }

    function fillTo32(prioOf) {
        let s = F.createState();
        const owners = [":1.1", ":1.2", ":1.3", ":1.4"];
        for (let i = 0; i < 32; i++)
            s = show(s, { id: "x" + i, priority: prioOf(i), sticky: false }, owners[Math.floor(i / 8)], i).state;
        return s;
    }

    function test_Q17_total_limit_evicts_lowest() {
        let s = fillTo32(function (i) { return i === 20 ? "low" : "normal"; });
        const r = show(s, { id: "new" }, F.BOB, 100);
        compare(F.closedOf(r.effects)[0], "x20:evicted");
        compare(r.state.ongoing.length, 32);
        // Among equals: stale before active, then the oldest.
        let s2 = fillTo32(function () { return "normal"; });
        s2 = F.ok(Q.update(s2, "x5", { staleAfter: 1 }, ":1.1", c(50))).state;
        s2 = advance(s2, 2000).state;
        compare(rec(s2, "x5").state, "stale");
        compare(F.closedOf(show(s2, { id: "n" }, F.BOB, 3000).effects)[0], "x5:evicted");
        // An active activity of equal rank is never pushed out by a newcomer (LimitReached);
        // a higher-ranked newcomer evicts the oldest of the lowest.
        const s3 = fillTo32(function () { return "normal"; });
        compare(Q.show(s3, { id: "n" }, F.BOB, c(3000)).error, "LimitReached");
        compare(F.closedOf(show(s3, { id: "n", priority: "high" }, F.BOB, 3000).effects)[0], "x0:evicted");
    }

    function test_Q17_newcomer_lowest_or_all_sticky() {
        const s = fillTo32(function () { return "normal"; });
        compare(Q.show(s, { id: "n", priority: "low" }, F.BOB, c(100)).error, "LimitReached");
        let st = F.createState();
        const owners = [":1.1", ":1.2", ":1.3", ":1.4"];
        for (let i = 0; i < 32; i++) st = show(st, { id: "s" + i, sticky: true }, owners[Math.floor(i / 8)], i).state;
        compare(Q.show(st, { id: "n", priority: "critical" }, F.BOB, c(100)).error, "LimitReached");
    }

    // ---- dismissal, disconnect, api.enabled --------------------------------------------------
    function test_Q18_user_dismissal() {
        let s = show(F.createState(), { id: "x" }).state;
        compare(F.closedOf(Q.dismiss(s, "x", c()).effects)[0], "x:dismissed");
        const f = flash(F.createState(), { title: "t" });
        compare(F.closedOf(Q.dismiss(f.state, f.result, c()).effects)[0], f.result + ":dismissed");
        compare(Q.dismiss(s, "nope", c()).result, false);
    }

    // Bulk dismissal closes each activity in queue order; critical and sticky ones only
    // with force; an ended activity leaves with its end reason; transients stay.
    function test_Q18a_dismiss_all() {
        let s = show(F.createState(), { id: "a" }).state;
        s = show(s, { id: "crit", priority: "critical" }, F.BOB, 10).state;
        s = show(s, { id: "b" }, F.BOB, 20).state;
        s = show(s, { id: "pin", sticky: true }, F.ALICE, 30).state;
        s = show(s, { id: "done", priority: "critical", dismissAfterEnd: 30 }, F.ALICE, 40).state;
        s = F.ok(Q.end(s, "done", {}, F.ALICE, c(50))).state;
        const f = flash(s, { title: "hud" }, F.ALICE, 60);
        s = f.state;
        compare(Q.isProtected(rec(s, "crit")), true);
        compare(Q.isProtected(rec(s, "pin")), true);
        compare(Q.isProtected(rec(s, "done")), false);           // ended: nothing left to protect
        compare(JSON.stringify(Q.dismissAllCounts(s)), JSON.stringify({ total: 5, dismissible: 3, kept: 2 }));
        const r = Q.dismissAll(s, false, c(100));
        compare(r.result, 3);
        compare(F.closedOf(r.effects).join(","), "a:dismissed,b:dismissed,done:ended");
        compare(r.state.ongoing.map(function (x) { return x.id; }).join(","), "crit,pin");
        verify(Q.find(r.state, f.result) !== null);               // a transient is not an activity
        const all = Q.dismissAll(r.state, true, c(200));
        compare(all.result, 2);
        compare(F.closedOf(all.effects).join(","), "crit:dismissed,pin:dismissed");
        compare(all.state.ongoing.length, 0);
        compare(Q.dismissAll(all.state, true, c(300)).result, 0);
    }

    function test_Q19_pause_rejects_transients() {
        let r = flash(F.createState(), { title: "on screen", duration: 5 });
        const w = flash(r.state, { kind: "status", title: "waiting" }, F.BOB, 10);
        const p = Q.setPaused(w.state, t0 + 3600000, c(20));
        const closed = F.closedOf(p.effects).sort().join(",");
        compare(closed, [r.result + ":rejected", w.result + ":rejected"].sort().join(","));
        const late = flash(p.state, { title: "new" }, F.ALICE, 30);
        compare(F.closedOf(late.effects)[0], late.result + ":rejected");
        compare(late.state.shown, null);
        // Resume.
        const resumed = Q.setPaused(late.state, 0, c(40)).state;
        compare(resumed.pausedUntil, 0);
    }

    function test_disconnect_removes_bound_and_listeners() {
        let s = show(F.createState(), { id: "bound", bound: true }).state;
        s = show(s, { id: "free", token: F.TOKEN }).state;
        s = F.ok(Q.update(s, "free", { token: F.TOKEN }, F.BOB, c())).state;
        let r = Q.disconnect(s, F.BOB, c(10));
        compare(r.effects.length, 0);
        compare(rec(r.state, "free").listeners.join(","), F.ALICE);
        r = Q.disconnect(r.state, F.ALICE, c(20));
        compare(F.closedOf(r.effects).join(","), "bound:disconnected");
        verify(rec(r.state, "free") !== null);          // not bound: stays
    }

    function test_api_disabled() {
        let s = show(F.createState(), { id: "ext" }).state;
        s = show(s, { id: "eyot.media", kind: "media" }, F.MEDIA).state;
        s = flash(s, { title: "t" }).state;
        const r = Q.setApiEnabled(s, false, c(10));
        compare(F.closedOf(r.effects).sort().join(","), ["ext:rejected", s.shown.id + ":rejected"].sort().join(","));
        verify(rec(r.state, "eyot.media") !== null);
        compare(Q.show(r.state, { id: "y" }, F.ALICE, c(20)).error, "Disabled");
        compare(Q.flash(r.state, { title: "y" }, F.ALICE, c(20)).error, "Disabled");
        verify(Q.flash(r.state, { kind: "hud", progress: 0.1 }, F.OSD, c(20)).error === undefined);
    }

    function test_mergeKey_ongoing() {
        let r = show(F.createState(), { id: "first", mergeKey: "build", title: "1" });
        r = show(r.state, { id: "second", mergeKey: "build", title: "2" }, F.ALICE, 10);
        compare(r.result, "first");
        compare(r.state.ongoing.length, 1);
        compare(rec(r.state, "first").title, "2");
        const other = show(r.state, { id: "third", mergeKey: "build" }, F.BOB, 20);
        compare(other.result, "third");
    }

    // ---- host-managed timer -----------------------------------------------------------
    function test_host_timer_lifecycle() {
        let s = show(F.createState(), { id: "tea", kind: "timer", title: "Tea", countdown: t0 + 60000 }).state;
        verify(Q.isHostTimer(rec(s, "tea")));
        // Pause stores the remaining time; resume moves the end.
        s = Q.timerCommand(s, "tea", "toggle", 0, c(20000)).state;
        compare(rec(s, "tea").hostTimer.remaining, 40000);
        compare(advance(s, 70000).effects.length, 0);
        s = Q.timerCommand(s, "tea", "toggle", 0, c(30000)).state;
        compare(rec(s, "tea").countdown, t0 + 70000);
        s = Q.timerCommand(s, "tea", "add", 0, c(30000)).state;
        compare(rec(s, "tea").countdown, t0 + 130000);
        s = Q.timerCommand(s, "tea", "wheel", -5, c(30000)).state;   // never below 10 s
        compare(rec(s, "tea").countdown, t0 + 40000);
        // At zero: ended with success, "Finished", an alert, 60 s window, closed with expired.
        const fin = advance(s, 40000);
        const x = rec(fin.state, "tea");
        compare(x.state, "ended");
        compare(x.endStatus, "success");
        compare(x.subtitle, "Finished");
        verify(x.timerFinished);
        compare(fin.effects[0].type, "timerFinished");   // reported even when hidden
        compare(fin.effects[0].id, "tea");
        compare(fin.effects[1].type, "alert");
        compare(F.closedOf(advance(fin.state, 100000).effects)[0], "tea:expired");
        // Cancel.
        const s2 = show(F.createState(), { id: "t", kind: "timer", countdown: t0 + 60000 }).state;
        compare(F.closedOf(Q.timerCommand(s2, "t", "cancel", 0, c(10)).effects)[0], "t:dismissed");
    }

    function test_client_timer_goes_stale_at_zero() {
        let s = show(F.createState(), { id: "t", kind: "timer", countdown: t0 + 5000,
                                        actions: [{ id: "snooze", label: "Snooze" }] }).state;
        verify(!Q.isHostTimer(rec(s, "t")));
        compare(Q.nextDeadline(s, c()), t0 + 5000);
        s = advance(s, 5000).state;
        compare(rec(s, "t").state, "stale");
        compare(Q.timerCommand(s, "t", "add", 0, c(6000)).result, false);
    }

    // ---- nearest deadline --------------------------------------------------------------
    function test_next_deadline() {
        let s = F.createState();
        compare(Q.nextDeadline(s, c()), 0);
        s = show(s, { id: "a", ttl: 100 }).state;
        compare(Q.nextDeadline(s, c()), t0 + 100000);
        s = show(s, { id: "b", timeout: 50 }).state;
        compare(Q.nextDeadline(s, c()), t0 + 50000);
        s = show(s, { id: "c", staleAfter: 20 }).state;
        compare(Q.nextDeadline(s, c()), t0 + 20000);
        s = flash(s, { title: "f" }).state;
        compare(Q.nextDeadline(s, c()), t0 + 2500);
        s = Q.freezeShown(s, c(100)).state;
        compare(Q.nextDeadline(s, c(100)), t0 + 20000);
    }
}
