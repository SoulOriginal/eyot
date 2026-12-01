// SPDX-License-Identifier: GPL-3.0-or-later
//
// Importance queue. Pure functions of (state, call, context):
// every operation copies the state, applies the change and returns
//   {state, effects, result?, error?, message?}
// Effects are plain objects:
//   {type: "closed", id, reason, listeners: [caller...]}      ActivityClosed for every listener
//   {type: "alert", id}                                        an accepted alert request
//   {type: "ignored", keys: [...]}                             unknown keys (debug log)
// The context is {now, settings, env, ui} (see engine.mjs); time is never read from the clock.

import * as A from "./activity.mjs";

export const MAX_ONGOING = 32;
export const MAX_PER_OWNER = 8;
export const MAX_WAITING = 16;
export const ALERT_INTERVAL_MS = 10000;
export const REQUEUE_MIN_MS = 500;
export const EXPANDED_TRANSIENT_LINGER_MS = 1000;
export const TIMER_FINISHED_DISMISS_MS = 60000;
export const TIMER_STEP_MS = 60000;
export const TIMER_MIN_MS = 10000;

export const TIMER_ACTIONS = {
    add: "eyot.timer.add",
    toggle: "eyot.timer.toggle",
    cancel: "eyot.timer.cancel"
};

export function createState() {
    return {
        seq: 0,           // creation counter: deterministic age ties
        idSeq: 0,         // counter of generated ids (a-<n>, t-<n>)
        ongoing: [],      // ongoing records (≤ 32)
        shown: null,      // the transient in the main pill
        waiting: [],      // waiting transients (≤ 16)
        chosen: "",       // chosen primary
        pausedUntil: 0,   // Unix ms; 0 = not paused
        apiEnabled: true
    };
}

// ---------------------------------------------------------------------------------------------
// Helpers

function copyRecord(r) {
    const c = Object.assign({}, r);
    c.listeners = r.listeners.slice();
    if (r.hostTimer) c.hostTimer = Object.assign({}, r.hostTimer);
    return c;
}

function copyState(s) {
    return {
        seq: s.seq,
        idSeq: s.idSeq,
        ongoing: s.ongoing.map(copyRecord),
        shown: s.shown ? copyRecord(s.shown) : null,
        waiting: s.waiting.map(copyRecord),
        chosen: s.chosen,
        pausedUntil: s.pausedUntil,
        apiEnabled: s.apiEnabled
    };
}

function settingsOf(ctx) {
    return (ctx && ctx.settings) || {};
}

function timeouts(ctx) {
    const t = settingsOf(ctx).timeouts || {};
    return {
        hud: t.hud !== undefined ? t.hud : 1.5,
        flash: t.flash !== undefined ? t.flash : 2.5,
        alert: t.alert !== undefined ? t.alert : 4,
        transientWait: t.transientWait !== undefined ? t.transientWait : 10
    };
}

function queueSettings(ctx) {
    const q = settingsOf(ctx).queue || {};
    let circles = q.maxCircles !== undefined ? q.maxCircles : 1;
    circles = Math.max(1, Math.min(2, Math.round(circles)));
    return { maxCircles: circles, keepMediaVisible: q.keepMediaVisible !== false };
}

function kindRanks(ctx) {
    const p = settingsOf(ctx).priorities || {};
    return A.kindRankTable(p.kindOrder);
}

function envOf(ctx) {
    return (ctx && ctx.env) || {};
}

function uiOf(ctx) {
    return (ctx && ctx.ui) || {};
}

export function isPaused(state, now) {
    return state.pausedUntil > 0 && now < state.pausedUntil;
}

// A built-in HUD: drawn in place while a card is open or a critical activity is primary,
// lives timeouts.hud after its last update.
export function isHud(rec) {
    return !!rec && rec.transient && rec.kind === "hud" && A.isBuiltinCaller(rec.owner);
}

export function isHostTimer(rec) {
    return !!rec && !rec.transient && !!rec.hostTimer;
}

function close(effects, rec, reason) {
    effects.push({ type: "closed", id: rec.id, reason: reason, listeners: rec.listeners.slice() });
}

function findIndex(list, id) {
    for (let i = 0; i < list.length; i++) if (list[i].id === id) return i;
    return -1;
}

function err(state, name, message) {
    return { state: state, effects: [], error: name, message: message };
}

// ---------------------------------------------------------------------------------------------
// Rank

function baseCompare(a, b, ranks) {
    const pa = A.PRIORITY_LEVEL[a.priority], pb = A.PRIORITY_LEVEL[b.priority];
    if (pa !== pb) return pb - pa;
    if (a.relevance !== b.relevance) return b.relevance - a.relevance;
    const ka = ranks[a.kind] !== undefined ? ranks[a.kind] : -1;
    const kb = ranks[b.kind] !== undefined ? ranks[b.kind] : -1;
    return kb - ka;
}

// Negative when `a` ranks higher. Ongoing: older first; transients: newer first.
export function compareRank(a, b, ranks) {
    const c = baseCompare(a, b, ranks);
    if (c !== 0) return c;
    if (a.transient) {
        if (a.created !== b.created) return b.created - a.created;
        return b.seq - a.seq;
    }
    if (a.created !== b.created) return a.created - b.created;
    return a.seq - b.seq;
}

export function sortByRank(list, ranks) {
    return list.slice().sort(function (a, b) { return compareRank(a, b, ranks); });
}

// ---------------------------------------------------------------------------------------------
// Candidates and placement 

export function matchesShowOver(rec, showOver) {
    const list = Array.isArray(showOver) ? showOver : ["critical", "call", "timerFinished"];
    for (let i = 0; i < list.length; i++) {
        const e = list[i];
        if (e === "critical" && rec.priority === "critical") return true;
        if (e === "timerFinished" && rec.timerFinished) return true;
        if (e === "hud" && rec.transient && rec.kind === "hud") return true;
        if (e === rec.kind && e !== "hud") return true;
    }
    return false;
}

function fullscreenAllows(rec, ctx) {
    const env = envOf(ctx);
    if (!env.fullscreen) return true;
    const fs = settingsOf(ctx).fullscreen || {};
    return matchesShowOver(rec, fs.showOver);
}

export function candidates(state, ctx) {
    const now = ctx.now;
    const paused = isPaused(state, now);
    const ranks = kindRanks(ctx);
    const out = [];
    for (let i = 0; i < state.ongoing.length; i++) {
        const r = state.ongoing[i];
        if (paused && r.priority !== "critical") continue;
        if (!fullscreenAllows(r, ctx)) continue;
        out.push(r);
    }
    return sortByRank(out, ranks);
}

export function isPlayingMedia(rec) {
    if (rec.kind !== "media" || rec.state === "ended") return false;
    if (A.isBuiltinCaller(rec.owner)) return !!rec.playing;
    return rec.state === "active";
}

// {primary, secondaries, overflow, candidates} — records, not copies.
export function placement(state, ctx) {
    const cands = candidates(state, ctx);
    const qs = queueSettings(ctx);
    let primary = null;
    if (state.chosen) {
        const idx = findIndex(cands, state.chosen);
        if (idx >= 0) {
            const chosen = cands[idx];
            let otherCritical = false;
            for (let i = 0; i < cands.length; i++)
                if (i !== idx && cands[i].priority === "critical") otherCritical = true;
            if (!otherCritical) primary = chosen;
        }
    }
    if (!primary && cands.length) primary = cands[0];
    const rest = cands.filter(function (r) { return r !== primary; });
    const secondaries = rest.slice(0, qs.maxCircles);
    if (qs.keepMediaVisible && secondaries.length) {
        let media = null;
        for (let i = 0; i < rest.length; i++) if (isPlayingMedia(rest[i])) { media = rest[i]; break; }
        if (media && secondaries.indexOf(media) < 0) secondaries[secondaries.length - 1] = media;
    }
    return {
        primary: primary,
        secondaries: secondaries,
        overflow: rest.length - secondaries.length,
        candidates: cands
    };
}

export function criticalPrimary(state, ctx) {
    const p = placement(state, ctx).primary;
    return !!p && p.priority === "critical";
}

// ---------------------------------------------------------------------------------------------
// Transient scheduling 

function transientDurationMs(rec, ctx) {
    if (rec.duration !== null && rec.duration !== undefined) return Math.round(rec.duration * 1000);
    const t = timeouts(ctx);
    return Math.round((isHud(rec) ? t.hud : t.flash) * 1000);
}

function startShown(rec, ctx) {
    const now = ctx.now;
    const ms = rec.remaining > 0 ? rec.remaining : transientDurationMs(rec, ctx);
    rec.remaining = 0;
    rec.waitingSince = 0;
    rec.shownAt = now;
    if (uiOf(ctx).pointerInside) {
        rec.expiresAt = 0;
        rec.frozenRemaining = ms;
    } else {
        rec.expiresAt = now + ms;
        rec.frozenRemaining = -1;
    }
}

function restartShown(rec, ctx) {
    const ms = transientDurationMs(rec, ctx);
    if (rec.held) return;
    if (rec.frozenRemaining >= 0) rec.frozenRemaining = ms;
    else rec.expiresAt = ctx.now + ms;
}

function canShow(rec, state, ctx) {
    if (isPaused(state, ctx.now)) return false;
    if (isHud(rec)) return true;
    if (uiOf(ctx).cardOpen) return false;
    return !criticalPrimary(state, ctx);
}

// Re-queues the shown transient with its remaining time, or drops it below 0.5 s.
function interruptShown(s, ctx, effects) {
    const rec = s.shown;
    if (!rec) return;
    let remaining = rec.frozenRemaining >= 0 ? rec.frozenRemaining : rec.expiresAt - ctx.now;
    if (rec.held) remaining = transientDurationMs(rec, ctx);
    s.shown = null;
    if (remaining >= REQUEUE_MIN_MS) {
        rec.remaining = remaining;
        rec.waitingSince = ctx.now;
        rec.expiresAt = 0;
        rec.frozenRemaining = -1;
        rec.held = false;
        s.waiting.push(rec);
    } else {
        close(effects, rec, "expired");
    }
}

// Brings the transient queue into a consistent state for the current context: interrupts a
// non-HUD transient under a critical primary, promotes the best eligible waiting one.
function settleTransients(s, ctx, effects) {
    if (s.shown && !isHud(s.shown) && criticalPrimary(s, ctx)) interruptShown(s, ctx, effects);
    if (s.shown) return;
    if (!s.waiting.length) return;
    const ranks = kindRanks(ctx);
    const order = sortByRank(s.waiting, ranks);
    for (let i = 0; i < order.length; i++) {
        const rec = order[i];
        if (!canShow(rec, s, ctx)) continue;
        s.waiting.splice(s.waiting.indexOf(rec), 1);
        startShown(rec, ctx);
        s.shown = rec;
        return;
    }
}

function removeOngoingAt(s, index, reason, effects) {
    const rec = s.ongoing[index];
    s.ongoing.splice(index, 1);
    if (s.chosen === rec.id) s.chosen = "";
    close(effects, rec, reason);
    return rec;
}

function finish(s, ctx, effects, extra) {
    settleTransients(s, ctx, effects);
    const out = { state: s, effects: effects };
    if (extra) {
        const k = Object.keys(extra);
        for (let i = 0; i < k.length; i++) out[k[i]] = extra[k[i]];
    }
    return out;
}

// ---------------------------------------------------------------------------------------------
// Ids and ownership

function idInUse(s, id) {
    return findIndex(s.ongoing, id) >= 0 || (s.shown && s.shown.id === id) || findIndex(s.waiting, id) >= 0;
}

function generateId(s, builtin, transient) {
    const prefix = (builtin ? A.RESERVED_PREFIX : "") + (transient ? "t-" : "a-");
    let id;
    do {
        s.idSeq += 1;
        id = prefix + s.idSeq;
    } while (idInUse(s, id));
    return id;
}

function nextSeq(s) {
    s.seq += 1;
    return s.seq;
}

// True if `caller` may change `rec`; registers the caller as a listener on token proof.
function authorise(rec, caller, token) {
    if (rec.owner === caller) return true;
    if (rec.token !== "" && A.tokensEqual(token, rec.token)) {
        if (rec.listeners.indexOf(caller) < 0) rec.listeners.push(caller);
        return true;
    }
    return false;
}

function alertAccepted(rec, ctx) {
    const now = ctx.now;
    if (rec.priority !== "critical") {
        if (envOf(ctx).dnd) return false;
        if (ctx.state && isPaused(ctx.state, now)) return false;
    }
    if (rec.lastAlertAt > 0 && now - rec.lastAlertAt < ALERT_INTERVAL_MS) return false;
    rec.lastAlertAt = now;
    return true;
}

function newRecord(s, id, caller, fields, now) {
    const rec = A.applyFields({}, fields);
    rec.id = id;
    rec.owner = caller;
    rec.listeners = [caller];
    rec.token = fields.token || "";
    rec.created = now;
    rec.updated = now;
    rec.seq = nextSeq(s);
    rec.state = "active";
    rec.transient = false;
    rec.endStatus = "";
    rec.dismissAt = 0;
    rec.closeReason = "";
    rec.lastAlertAt = 0;
    rec.timerFinished = false;
    rec.hostTimer = null;
    configureTimer(rec, now);
    return rec;
}

// A timer with a countdown and no client actions is host-managed.
function configureTimer(rec, now) {
    if (rec.kind === "timer" && rec.countdown > 0 && rec.actions.length === 0) {
        const prev = rec.hostTimer;
        if (prev && prev.paused) rec.hostTimer = { paused: true, remaining: Math.max(0, rec.countdown - now) };
        else rec.hostTimer = { paused: false, remaining: 0 };
    } else {
        rec.hostTimer = null;
    }
}

// ---------------------------------------------------------------------------------------------
// Eviction

function evictionOrder(a, b, ranks) {
    const c = baseCompare(b, a, ranks);           // lowest rank first
    if (c !== 0) return c;
    const so = { ended: 0, stale: 1, active: 2 };
    if (so[a.state] !== so[b.state]) return so[a.state] - so[b.state];
    if (a.created !== b.created) return a.created - b.created;   // oldest first
    return a.seq - b.seq;
}

export function evictionCandidate(state, ranks) {
    const list = state.ongoing.filter(function (r) { return !r.sticky; });
    if (!list.length) return null;
    list.sort(function (a, b) { return evictionOrder(a, b, ranks); });
    return list[0];
}

// ---------------------------------------------------------------------------------------------
// API operations

function normOptions(caller, ctx, mode) {
    return { mode: mode, builtin: A.isBuiltinCaller(caller), pathChecker: ctx.pathChecker || null };
}

// Show. props.id is the id argument ("" = generate).
export function show(state, props, caller, ctx) {
    const now = ctx.now;
    const builtin = A.isBuiltinCaller(caller);
    if (!state.apiEnabled && !builtin) return err(state, "Disabled", "activities from API clients are turned off");
    let id = props && typeof props.id === "string" ? props.id : "";
    if (props && props.id !== undefined && typeof props.id !== "string")
        return err(state, "InvalidArgument", "id: expected a string");
    if (id !== "" && !A.isValidId(id)) return err(state, "InvalidArgument", "id: invalid identifier");
    if (!builtin && id.indexOf(A.RESERVED_PREFIX) === 0)
        return err(state, "InvalidArgument", "id: the eyot. prefix is reserved");
    const n = A.normalizeActivity(props, normOptions(caller, ctx, "show"));
    if (!n.ok) return err(state, n.error, n.message);
    const fields = n.fields;
    const s = copyState(state);
    const effects = [];
    if (n.ignored.length) effects.push({ type: "ignored", keys: n.ignored });
    const ranks = kindRanks(ctx);

    if (fields.mergeKey !== "") {
        for (let i = 0; i < s.ongoing.length; i++) {
            const r = s.ongoing[i];
            if (r.owner === caller && r.mergeKey === fields.mergeKey && r.state !== "ended") {
                id = r.id;
                break;
            }
        }
    }
    if (id !== "" && ((s.shown && s.shown.id === id) || findIndex(s.waiting, id) >= 0))
        return err(state, "InvalidArgument", "id: in use by a transient");

    let index = id === "" ? -1 : findIndex(s.ongoing, id);
    if (index >= 0) {
        const old = s.ongoing[index];
        if (!authorise(old, caller, fields.token)) return err(state, "NotOwner", "the activity belongs to another owner");
        if (old.state !== "ended") {
            const rec = newRecord(s, id, old.owner, fields, now);
            rec.token = old.token;
            rec.listeners = old.listeners;
            rec.created = old.created;
            rec.seq = old.seq;
            rec.lastAlertAt = old.lastAlertAt;
            if (old.hostTimer && rec.hostTimer && old.hostTimer.paused && rec.countdown === old.countdown)
                rec.hostTimer = old.hostTimer;
            s.ongoing[index] = rec;
            const alert = n.alert && alertAccepted(rec, { now: now, env: ctx.env, state: s });
            if (alert) effects.push({ type: "alert", id: id });
            return finish(s, ctx, effects, { result: id });
        }
        // An ended activity is closed with "replaced"; a new one starts with that id.
        removeOngoingAt(s, index, "replaced", effects);
        index = -1;
    }

    if (id === "") id = generateId(s, builtin, false);
    if (!builtin) {
        let mine = 0;
        for (let i = 0; i < s.ongoing.length; i++) if (s.ongoing[i].owner === caller) mine++;
        if (mine >= MAX_PER_OWNER) return err(state, "LimitReached", "at most 8 activities per owner");
    }
    const rec = newRecord(s, id, caller, fields, now);
    if (s.ongoing.length >= MAX_ONGOING) {
        const victim = evictionCandidate(s, ranks);
        if (!victim) return err(state, "LimitReached", "the island is full of sticky activities");
        // The newcomer must outrank an active victim; an ended or stale one of equal rank goes too.
        const order = baseCompare(rec, victim, ranks);              // negative: rec ranks higher
        if (order > 0 || (order === 0 && victim.state === "active"))
            return err(state, "LimitReached", "the island is full of activities of equal or higher rank");
        removeOngoingAt(s, s.ongoing.indexOf(victim), "evicted", effects);
    }
    s.ongoing.push(rec);
    const alert = n.alert && alertAccepted(rec, { now: now, env: ctx.env, state: s });
    if (alert) effects.push({ type: "alert", id: id });
    return finish(s, ctx, effects, { result: id });
}

// Update. A dictionary with only `token` is a claim and changes nothing else.
export function update(state, id, props, caller, ctx) {
    const now = ctx.now;
    if (typeof id !== "string" || !A.isValidId(id)) return err(state, "InvalidArgument", "id: invalid identifier");
    const s = copyState(state);
    const effects = [];
    const index = findIndex(s.ongoing, id);
    const transient = index < 0 ? findTransient(s, id) : null;
    if (index < 0 && !transient) return err(state, "UnknownActivity", "no activity " + id);
    if (transient) {
        if (transient.owner !== caller) return err(state, "NotOwner", "the transient belongs to another owner");
        const n = A.normalizeActivity(props, normOptions(caller, ctx, "flashUpdate"));
        if (!n.ok) return err(state, n.error, n.message);
        if (n.ignored.length) effects.push({ type: "ignored", keys: n.ignored });
        const merged = A.applyFields(transient, n.fields);
        const chk = A.checkMerged(merged);
        if (!chk.ok) return err(state, chk.error, chk.message);
        Object.assign(transient, merged);
        transient.updated = now;
        if (s.shown === transient) restartShown(transient, ctx);
        return finish(s, ctx, effects, { result: true });
    }
    const rec = s.ongoing[index];
    if (rec.state === "ended") return err(state, "UnknownActivity", "the activity has ended");
    const n = A.normalizeActivity(props, normOptions(caller, ctx, "update"));
    if (!n.ok) return err(state, n.error, n.message);
    if (!authorise(rec, caller, n.fields.token)) return err(state, "NotOwner", "the activity belongs to another owner");
    if (n.ignored.length) effects.push({ type: "ignored", keys: n.ignored });
    const keys = Object.keys(n.fields).filter(function (k) { return k !== "token"; });
    if (keys.length === 0 && !n.alert && n.fields.token !== undefined)
        return finish(s, ctx, effects, { result: true });            // claim only
    const merged = A.applyFields(rec, n.fields);
    const chk = A.checkMerged(merged);
    if (!chk.ok) return err(state, chk.error, chk.message);
    merged.updated = now;
    if (merged.state === "stale") merged.state = "active";
    if (n.fields.kind !== undefined || n.fields.countdown !== undefined || n.fields.actions !== undefined)
        configureTimer(merged, now);
    s.ongoing[index] = merged;
    if (n.alert && alertAccepted(merged, { now: now, env: ctx.env, state: s })) effects.push({ type: "alert", id: id });
    return finish(s, ctx, effects, { result: true });
}

function findTransient(s, id) {
    if (s.shown && s.shown.id === id) return s.shown;
    const i = findIndex(s.waiting, id);
    return i >= 0 ? s.waiting[i] : null;
}

function removeTransient(s, rec, reason, effects) {
    if (s.shown === rec) s.shown = null;
    else {
        const i = s.waiting.indexOf(rec);
        if (i >= 0) s.waiting.splice(i, 1);
    }
    close(effects, rec, reason);
}

// Ends an ongoing activity: removed now (dismissAfter 0) or kept in state ended.
function endRecord(s, index, status, dismissAfterS, reason, now, effects) {
    const rec = s.ongoing[index];
    const d = dismissAfterS === null || dismissAfterS === undefined ? rec.dismissAfterEnd : dismissAfterS;
    if (d <= 0) {
        removeOngoingAt(s, index, reason, effects);
        return;
    }
    rec.state = "ended";
    rec.endStatus = status;
    rec.dismissAt = now + Math.round(d * 1000);
    rec.closeReason = reason;
    if (rec.hostTimer) rec.hostTimer.paused = false;
}

// End. Idempotent for ended activities; ends transients early.
export function end(state, id, options, caller, ctx) {
    const now = ctx.now;
    if (typeof id !== "string" || !A.isValidId(id)) return err(state, "InvalidArgument", "id: invalid identifier");
    const o = A.normalizeEndOptions(options, normOptions(caller, ctx, "update"));
    if (!o.ok) return err(state, o.error, o.message);
    const s = copyState(state);
    const effects = [];
    if (o.ignored.length) effects.push({ type: "ignored", keys: o.ignored });
    const index = findIndex(s.ongoing, id);
    if (index < 0) {
        const t = findTransient(s, id);
        if (!t) return err(state, "UnknownActivity", "no activity " + id);
        if (t.owner !== caller) return err(state, "NotOwner", "the transient belongs to another owner");
        removeTransient(s, t, "ended", effects);
        return finish(s, ctx, effects, { result: true });
    }
    const rec = s.ongoing[index];
    if (!authorise(rec, caller, o.token)) return err(state, "NotOwner", "the activity belongs to another owner");
    if (rec.state === "ended") return finish(s, ctx, effects, { result: true });
    if (o.final) {
        const merged = A.applyFields(rec, o.final);
        const chk = A.checkMerged(merged);
        if (!chk.ok) return err(state, chk.error, chk.message);
        merged.updated = now;
        s.ongoing[index] = merged;
    }
    endRecord(s, index, o.status, o.dismissAfter, "ended", now, effects);
    return finish(s, ctx, effects, { result: true });
}

// Flash.
export function flash(state, props, caller, ctx) {
    const now = ctx.now;
    const builtin = A.isBuiltinCaller(caller);
    if (!state.apiEnabled && !builtin) return err(state, "Disabled", "activities from API clients are turned off");
    const n = A.normalizeActivity(props, normOptions(caller, ctx, "flash"));
    if (!n.ok) return err(state, n.error, n.message);
    const s = copyState(state);
    const effects = [];
    if (n.ignored.length) effects.push({ type: "ignored", keys: n.ignored });
    const ranks = kindRanks(ctx);
    const fields = n.fields;

    // Merge: same owner and merge key as the shown or a waiting transient.
    if (fields.mergeKey !== "") {
        const pool = (s.shown ? [s.shown] : []).concat(s.waiting);
        for (let i = 0; i < pool.length; i++) {
            const t = pool[i];
            if (t.owner === caller && t.mergeKey === fields.mergeKey) {
                const keep = { id: t.id, owner: t.owner, listeners: t.listeners, created: t.created, seq: t.seq,
                               shownAt: t.shownAt, expiresAt: t.expiresAt, frozenRemaining: t.frozenRemaining,
                               waitingSince: t.waitingSince, remaining: t.remaining, held: t.held,
                               expandable: t.expandable, nudge: t.nudge };
                const previous = t.progress;
                const merged = A.applyFields(t, fields);
                Object.assign(t, merged, keep);
                if (builtin && fields.expandable !== undefined) t.expandable = !!fields.expandable;
                // The same 0 % or 100 % value again (pressing beyond the limit) nudges the bar.
                if ((fields.progress === 0 || fields.progress === 1) && fields.progress === previous)
                    t.nudge = (t.nudge || 0) + 1;
                t.updated = now;
                if (s.shown === t) restartShown(t, ctx);
                return finish(s, ctx, effects, { result: t.id });
            }
        }
    }

    const id = generateId(s, builtin, true);
    const rec = A.applyFields({}, fields);
    rec.id = id;
    rec.owner = caller;
    rec.listeners = [caller];
    rec.token = "";
    rec.created = now;
    rec.updated = now;
    rec.seq = nextSeq(s);
    rec.state = "active";
    rec.transient = true;
    rec.expandable = builtin && !!fields.expandable;
    rec.shownAt = 0;
    rec.expiresAt = 0;
    rec.frozenRemaining = -1;
    rec.waitingSince = now;
    rec.remaining = 0;
    rec.held = false;
    rec.nudge = 0;

    if (isPaused(s, now)) {
        close(effects, rec, "rejected");
        return finish(s, ctx, effects, { result: id });
    }
    // Same kind as the one on screen: replaces it at once.
    if (s.shown && s.shown.kind === rec.kind && canShow(rec, s, ctx)) {
        const old = s.shown;
        s.shown = null;
        close(effects, old, "replaced");
        startShown(rec, ctx);
        s.shown = rec;
        return finish(s, ctx, effects, { result: id });
    }
    if (!s.shown && canShow(rec, s, ctx) && !s.waiting.some(function (w) {
        return canShow(w, s, ctx) && compareRank(w, rec, ranks) < 0; })) {
        startShown(rec, ctx);
        s.shown = rec;
        return finish(s, ctx, effects, { result: id });
    }
    if (s.waiting.length >= MAX_WAITING) {
        const order = s.waiting.slice().sort(function (a, b) {
            const c = baseCompare(b, a, ranks);
            if (c !== 0) return c;
            return a.created !== b.created ? a.created - b.created : a.seq - b.seq;
        });
        const lowest = order[0];
        if (compareRank(rec, lowest, ranks) >= 0)
            return err(state, "LimitReached", "the transient queue is full");
        removeTransient(s, lowest, "evicted", effects);
    }
    s.waiting.push(rec);
    return finish(s, ctx, effects, { result: id });
}

// List: the caller's own and claimed activities and transients, in rank order.
export function list(state, caller, ctx) {
    const ranks = kindRanks(ctx);
    const mine = function (r) { return r.owner === caller || r.listeners.indexOf(caller) >= 0; };
    const ongoing = sortByRank(state.ongoing.filter(mine), ranks);
    const trans = (state.shown ? [state.shown] : []).concat(sortByRank(state.waiting, ranks)).filter(mine);
    return ongoing.concat(trans).map(A.publicRecord);
}

// ---------------------------------------------------------------------------------------------
// Host and user operations

// The owner (or a listener) left the bus.
export function disconnect(state, caller, ctx) {
    const s = copyState(state);
    const effects = [];
    for (let i = s.ongoing.length - 1; i >= 0; i--) {
        const r = s.ongoing[i];
        if (r.bound && r.owner === caller) {
            const li = r.listeners.indexOf(caller);
            if (li >= 0) r.listeners.splice(li, 1);
            removeOngoingAt(s, i, "disconnected", effects);
        }
    }
    const all = s.ongoing.concat(s.waiting, s.shown ? [s.shown] : []);
    for (let i = 0; i < all.length; i++) {
        const li = all[i].listeners.indexOf(caller);
        if (li >= 0) all[i].listeners.splice(li, 1);
    }
    return finish(s, ctx, effects);
}

// User dismissal. Ended activities leave with "ended".
export function dismiss(state, id, ctx) {
    const s = copyState(state);
    const effects = [];
    const index = findIndex(s.ongoing, id);
    if (index >= 0) {
        const rec = s.ongoing[index];
        removeOngoingAt(s, index, rec.state === "ended" ? (rec.closeReason || "ended") : "dismissed", effects);
        return finish(s, ctx, effects, { result: true });
    }
    const t = findTransient(s, id);
    if (t) {
        removeTransient(s, t, "dismissed", effects);
        return finish(s, ctx, effects, { result: true });
    }
    return finish(s, ctx, effects, { result: false });
}

// A bulk dismissal keeps `critical` and sticky activities unless the user confirmed.
export function isProtected(rec) {
    return !!rec && rec.state !== "ended" && (rec.priority === "critical" || !!rec.sticky);
}

// How many ongoing activities a bulk dismissal would close and how many it keeps.
export function dismissAllCounts(state) {
    let kept = 0;
    for (let i = 0; i < state.ongoing.length; i++) if (isProtected(state.ongoing[i])) kept++;
    return { total: state.ongoing.length, dismissible: state.ongoing.length - kept, kept: kept };
}

// User dismissal of every ongoing activity, each closed as by dismiss() and in queue order;
// protected ones (isProtected) only with `force`. Transients are left alone. result = the number closed.
export function dismissAll(state, force, ctx) {
    const s = copyState(state);
    const effects = [];
    const ids = s.ongoing.filter(function (r) { return force || !isProtected(r); })
                         .map(function (r) { return r.id; });
    for (let i = 0; i < ids.length; i++) {
        const index = findIndex(s.ongoing, ids[i]);
        const rec = s.ongoing[index];
        removeOngoingAt(s, index, rec.state === "ended" ? (rec.closeReason || "ended") : "dismissed", effects);
    }
    return finish(s, ctx, effects, { result: ids.length });
}

// The user chose a primary (circle click, swap, wheel cycle, list selection).
export function choose(state, id, ctx) {
    const s = copyState(state);
    if (findIndex(s.ongoing, id) >= 0) s.chosen = id;
    return finish(s, ctx, []);
}

// Wheel cycling: the next (dir > 0) or previous candidate becomes the chosen primary.
export function cycle(state, dir, ctx) {
    const p = placement(state, ctx);
    const c = p.candidates;
    if (c.length < 2 || !p.primary) return finish(copyState(state), ctx, []);
    const i = c.indexOf(p.primary);
    const next = c[(i + (dir > 0 ? 1 : c.length - 1)) % c.length];
    return choose(state, next.id, ctx);
}

export function swap(state, ctx) {
    const p = placement(state, ctx);
    if (!p.secondaries.length) return finish(copyState(state), ctx, []);
    return choose(state, p.secondaries[0].id, ctx);
}

// Pause until `until` (0 resumes). Transients are dropped while paused (rejected).
export function setPaused(state, until, ctx) {
    const s = copyState(state);
    const effects = [];
    s.pausedUntil = until > ctx.now ? until : 0;
    if (s.pausedUntil > 0) {
        if (s.shown) removeTransient(s, s.shown, "rejected", effects);
        while (s.waiting.length) removeTransient(s, s.waiting[0], "rejected", effects);
    }
    return finish(s, ctx, effects);
}

// api.enabled turned off: external activities are removed with "rejected".
export function setApiEnabled(state, enabled, ctx) {
    const s = copyState(state);
    const effects = [];
    s.apiEnabled = !!enabled;
    if (!s.apiEnabled) {
        for (let i = s.ongoing.length - 1; i >= 0; i--)
            if (!A.isBuiltinCaller(s.ongoing[i].owner)) removeOngoingAt(s, i, "rejected", effects);
        if (s.shown && !A.isBuiltinCaller(s.shown.owner)) removeTransient(s, s.shown, "rejected", effects);
        for (let i = s.waiting.length - 1; i >= 0; i--)
            if (!A.isBuiltinCaller(s.waiting[i].owner)) removeTransient(s, s.waiting[i], "rejected", effects);
    }
    return finish(s, ctx, effects);
}

// The pointer entered (freeze) or left (resume with at least 1 s) the island.
export function freezeShown(state, ctx) {
    const s = copyState(state);
    const t = s.shown;
    if (t && !t.held && t.frozenRemaining < 0) {
        t.frozenRemaining = Math.max(0, t.expiresAt - ctx.now);
        t.expiresAt = 0;
    }
    return finish(s, ctx, []);
}

export function resumeShown(state, ctx) {
    const s = copyState(state);
    const t = s.shown;
    if (t && !t.held && t.frozenRemaining >= 0) {
        t.expiresAt = ctx.now + Math.max(t.frozenRemaining, 1000);
        t.frozenRemaining = -1;
    }
    return finish(s, ctx, []);
}

// An expandable transient whose card is open stays; when the card closes it leaves after 1 s.
export function holdShown(state, held, ctx) {
    const s = copyState(state);
    const t = s.shown;
    if (t && t.expandable) {
        if (held && !t.held) {
            t.held = true;
            t.expiresAt = 0;
            t.frozenRemaining = -1;
        } else if (!held && t.held) {
            t.held = false;
            t.expiresAt = ctx.now + EXPANDED_TRANSIENT_LINGER_MS;
        }
    }
    return finish(s, ctx, []);
}

// An alert pre-empts a shown non-HUD transient.
export function preemptShown(state, ctx) {
    const s = copyState(state);
    const effects = [];
    if (s.shown && !isHud(s.shown)) interruptShown(s, ctx, effects);
    return { state: s, effects: effects };
}

// Host-managed timer actions and wheel. op: "add", "toggle", "cancel", "wheel".
export function timerCommand(state, id, op, steps, ctx) {
    const now = ctx.now;
    const s = copyState(state);
    const effects = [];
    const index = findIndex(s.ongoing, id);
    if (index < 0) return finish(s, ctx, effects, { result: false });
    const rec = s.ongoing[index];
    if (!rec.hostTimer || rec.state === "ended") return finish(s, ctx, effects, { result: false });
    const t = rec.hostTimer;
    const remaining = t.paused ? t.remaining : Math.max(0, rec.countdown - now);
    let next = remaining;
    if (op === "cancel") {
        removeOngoingAt(s, index, "dismissed", effects);
        return finish(s, ctx, effects, { result: true });
    } else if (op === "add") {
        next = remaining + TIMER_STEP_MS;
    } else if (op === "wheel") {
        next = Math.max(TIMER_MIN_MS, remaining + steps * TIMER_STEP_MS);
    } else if (op === "toggle") {
        if (t.paused) {
            t.paused = false;
            rec.countdown = now + t.remaining;
            t.remaining = 0;
        } else {
            t.paused = true;
            t.remaining = remaining;
        }
        rec.updated = now;
        return finish(s, ctx, effects, { result: true });
    } else {
        return finish(s, ctx, effects, { result: false });
    }
    if (t.paused) t.remaining = next;
    else rec.countdown = now + next;
    rec.updated = now;
    return finish(s, ctx, effects, { result: true });
}

// ---------------------------------------------------------------------------------------------
// Time

function finishTimer(s, index, ctx, effects) {
    const rec = s.ongoing[index];
    rec.subtitle = qsTr("Finished");
    rec.timerFinished = true;
    rec.updated = ctx.now;
    endRecord(s, index, "success", TIMER_FINISHED_DISMISS_MS / 1000, "expired", ctx.now, effects);
    // Reported even when the timer is hidden behind more important activities.
    effects.push({ type: "timerFinished", id: rec.id });
    if (alertAccepted(rec, { now: ctx.now, env: ctx.env, state: s })) effects.push({ type: "alert", id: rec.id });
}

// Applies every deadline that is due at ctx.now.
export function advance(state, ctx) {
    const now = ctx.now;
    const s = copyState(state);
    const effects = [];
    const t = timeouts(ctx);
    if (s.pausedUntil > 0 && now >= s.pausedUntil) s.pausedUntil = 0;
    for (let i = s.ongoing.length - 1; i >= 0; i--) {
        const r = s.ongoing[i];
        if (now >= r.created + r.ttl * 1000) {
            removeOngoingAt(s, i, "expired", effects);
            continue;
        }
        if (r.state === "ended") {
            if (now >= r.dismissAt) removeOngoingAt(s, i, r.closeReason || "ended", effects);
            continue;
        }
        if (!r.sticky && r.timeout > 0 && now >= r.updated + Math.min(r.timeout, r.ttl) * 1000) {
            removeOngoingAt(s, i, "expired", effects);
            continue;
        }
        if (r.hostTimer) {
            if (!r.hostTimer.paused && now >= r.countdown) {
                finishTimer(s, i, ctx, effects);
                continue;
            }
        } else if (r.state === "active" && r.kind === "timer" && r.countdown > 0 &&
                   now >= r.countdown && r.updated < r.countdown) {
            r.state = "stale";                                    // client timer at zero
        }
        if (r.state === "active" && r.staleAfter > 0 && now >= r.updated + r.staleAfter * 1000)
            r.state = "stale";
    }
    if (s.shown && !s.shown.held && s.shown.expiresAt > 0 && now >= s.shown.expiresAt)
        removeTransient(s, s.shown, "expired", effects);
    const waitMs = t.transientWait * 1000;
    for (let i = s.waiting.length - 1; i >= 0; i--) {
        const w = s.waiting[i];
        if (now >= w.waitingSince + waitMs) removeTransient(s, w, "expired", effects);
    }
    return finish(s, ctx, effects);
}

// The nearest future deadline of the queue (ms) or 0 if none. See deadlines.mjs for the UI part.
export function nextDeadline(state, ctx) {
    const t = timeouts(ctx);
    let best = 0;
    const consider = function (at) {
        if (at > 0 && (best === 0 || at < best)) best = at;
    };
    if (state.pausedUntil > 0) consider(state.pausedUntil);
    for (let i = 0; i < state.ongoing.length; i++) {
        const r = state.ongoing[i];
        consider(r.created + r.ttl * 1000);
        if (r.state === "ended") {
            consider(r.dismissAt);
            continue;
        }
        if (!r.sticky && r.timeout > 0) consider(r.updated + Math.min(r.timeout, r.ttl) * 1000);
        if (r.state === "active" && r.staleAfter > 0) consider(r.updated + r.staleAfter * 1000);
        if (r.hostTimer) {
            if (!r.hostTimer.paused) consider(r.countdown);
        } else if (r.state === "active" && r.kind === "timer" && r.countdown > 0 && r.updated < r.countdown) {
            consider(r.countdown);
        }
    }
    if (state.shown && !state.shown.held && state.shown.expiresAt > 0) consider(state.shown.expiresAt);
    for (let i = 0; i < state.waiting.length; i++) consider(state.waiting[i].waitingSince + t.transientWait * 1000);
    return best;
}

// Re-evaluates the transient queue after a change of context (card opened or closed, pause,
// critical primary) without any other change.
export function settle(state, ctx) {
    const s = copyState(state);
    return finish(s, ctx, []);
}

export function find(state, id) {
    const i = findIndex(state.ongoing, id);
    if (i >= 0) return state.ongoing[i];
    return findTransient(state, id);
}

export function ongoingCount(state) {
    return state.ongoing.length;
}
