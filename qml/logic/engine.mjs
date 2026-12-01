// SPDX-License-Identifier: GPL-3.0-or-later
//
// The island engine: one pure reducer over the queue (queue.mjs) and the per-screen UI state
// (presenter.mjs), plus the presentation object that the views draw (see the data flow below).
// IslandModel.qml is a thin wrapper around it. Every function takes `now` (Unix ms)
// and returns a new world; nothing here reads the clock.
//
// world = {queue, ui, settings, tokens, env, pathChecker}
//   settings: validated settings (schema.mjs); tokens: resolved preset tokens (tokens.mjs);
//   env: {dnd, fullscreen, sharing, screenWidth, privacy: {microphone, camera, screen},
//         clock: {timeText, dateText, nextDateChange}, statusWidth}
// Effects returned to the wrapper:
//   {type: "closed", id, reason, listeners}   → ActivityClosed for each listener
//   {type: "action", id, actionId, listeners} → ActionInvoked for each listener
//   {type: "wheel", id, steps, listeners}     → a built-in source handles the wheel (media volume)
//   {type: "settings"}                        → start the settings application
//   {type: "ignored", keys}                   → unknown keys, debug log only

import * as A from "./activity.mjs";
import * as Q from "./queue.mjs";
import * as P from "./presenter.mjs";
import * as L from "./layout.mjs";
import * as T from "./tokens.mjs";
import * as S from "./schema.mjs";

export const TIMER_OWNER = "builtin:timer";

export function createWorld(options) {
    const o = options || {};
    return {
        queue: Q.createState(),
        ui: P.createUi(),
        settings: o.settings || S.defaultSettings(),
        tokens: o.tokens || T.defaultTokens(),
        env: Object.assign({ dnd: false, fullscreen: false, sharing: false, screenWidth: 1920 }, o.env || {}),
        pathChecker: o.pathChecker || null
    };
}

function withQueue(world, queue) {
    return { queue: queue, ui: world.ui, settings: world.settings, tokens: world.tokens, env: world.env,
             pathChecker: world.pathChecker };
}

function withUi(world, ui) {
    return { queue: world.queue, ui: ui, settings: world.settings, tokens: world.tokens, env: world.env,
             pathChecker: world.pathChecker };
}

function ctx(world, now) {
    return P.queueContext(world, now);
}

// Applies queue effects: alerts open cards; everything else goes to the wrapper.
function absorb(world, effects, now, out) {
    let w = world;
    for (let i = 0; i < effects.length; i++) {
        const e = effects[i];
        if (e.type === "alert") {
            const rec = Q.find(w.queue, e.id);
            if (!rec) continue;
            const r = P.applyAlert(w, rec, now);
            w = withUi(w, r.ui);
            w = commands(w, r.commands, now, out);
        } else {
            out.push(e);
        }
    }
    return w;
}

function startTimer(world, minutes, now, out) {
    const id = A.RESERVED_PREFIX + "timer." + (world.queue.seq + 1);
    const r = Q.show(world.queue, { id: id, kind: "timer", title: qsTr("Timer"),
                                    countdown: now + Math.round(minutes * 60000) }, TIMER_OWNER, ctx(world, now));
    if (r.error) return world;
    return absorb(withQueue(world, r.state), r.effects, now, out);
}

// Applies presenter commands to the queue.
function commands(world, list, now, out) {
    let w = world;
    for (let i = 0; i < list.length; i++) {
        const c = list[i];
        const cx = ctx(w, now);
        let r = null;
        switch (c.op) {
        case "choose": r = Q.choose(w.queue, c.id, cx); break;
        case "swap": r = Q.swap(w.queue, cx); break;
        case "cycle": r = Q.cycle(w.queue, c.dir, cx); break;
        case "dismiss": r = Q.dismiss(w.queue, c.id, cx); break;
        case "dismissAll": r = Q.dismissAll(w.queue, !!c.force, cx); break;
        case "pause": r = Q.setPaused(w.queue, c.until, cx); break;
        case "timer": r = Q.timerCommand(w.queue, c.id, c.cmd, c.steps || 0, cx); break;
        case "freeze": r = Q.freezeShown(w.queue, cx); break;
        case "resume": r = Q.resumeShown(w.queue, cx); break;
        case "preempt": r = Q.preemptShown(w.queue, cx); break;
        case "startTimer":
            w = startTimer(w, c.minutes, now, out);
            continue;
        }
        if (r) w = absorb(withQueue(w, r.state), r.effects, now, out);
    }
    return w;
}

// Brings the UI and the transient queue into agreement after any change.
function reconcile(world, now, out) {
    let w = world;
    for (let pass = 0; pass < 3; pass++) {
        const before = w.ui.card.mode + "|" + w.ui.card.id + "|" + (w.queue.shown ? w.queue.shown.id : "") +
                       "|" + w.queue.waiting.length;
        w = withUi(w, P.reconcileUi(w, now));
        const c = w.ui.card;
        const holdTransient = c.mode !== "" && c.type === "transient";
        if (w.queue.shown && !!w.queue.shown.held !== holdTransient) {
            const h = Q.holdShown(w.queue, holdTransient, ctx(w, now));
            w = absorb(withQueue(w, h.state), h.effects, now, out);
        }
        const r = Q.settle(w.queue, ctx(w, now));
        w = absorb(withQueue(w, r.state), r.effects, now, out);
        const after = w.ui.card.mode + "|" + w.ui.card.id + "|" + (w.queue.shown ? w.queue.shown.id : "") +
                      "|" + w.queue.waiting.length;
        if (before === after) break;
    }
    return w;
}

function apiResult(world, r, now) {
    if (r.error) return { world: world, error: r.error, message: r.message, effects: [] };
    const out = [];
    let w = absorb(withQueue(world, r.state), r.effects, now, out);
    w = reconcile(w, now, out);
    return { world: w, result: r.result, effects: out };
}

// ---------------------------------------------------------------------------------------------
// API. Results: {world, result, effects} or {world, error, message, effects: []}.

export function apiShow(world, props, caller, now) {
    return apiResult(world, Q.show(world.queue, props, caller, ctx(world, now)), now);
}

export function apiUpdate(world, id, props, caller, now) {
    return apiResult(world, Q.update(world.queue, id, props, caller, ctx(world, now)), now);
}

export function apiEnd(world, id, options, caller, now) {
    return apiResult(world, Q.end(world.queue, id, options, caller, ctx(world, now)), now);
}

export function apiFlash(world, props, caller, now) {
    return apiResult(world, Q.flash(world.queue, props, caller, ctx(world, now)), now);
}

// Whether an ongoing activity or a transient (shown or waiting) has this id.
export function hasActivity(world, id) {
    return !!Q.find(world.queue, id);
}

export function apiList(world, caller, now) {
    return Q.list(world.queue, caller, ctx(world, now));
}

// The user dismissed every ongoing activity (protected ones only with `force`, i.e. after a
// confirmation). result = the number closed.
export function dismissAll(world, force, now) {
    return apiResult(world, Q.dismissAll(world.queue, !!force, ctx(world, now)), now);
}

export function disconnect(world, caller, now) {
    return apiResult(world, Q.disconnect(world.queue, caller, ctx(world, now)), now);
}

// ---------------------------------------------------------------------------------------------
// User input, time and inputs from the host

export function user(world, event, now) {
    const r = P.handleUser(world, event, now);
    const out = r.effects.slice();
    let w = withUi(world, r.ui);
    w = commands(w, r.commands, now, out);
    w = reconcile(w, now, out);
    return { world: w, effects: out };
}

// Applies every deadline due at `now` (queue first, then the UI).
export function tick(world, now) {
    const out = [];
    const r = Q.advance(world.queue, ctx(world, now));
    let w = absorb(withQueue(world, r.state), r.effects, now, out);
    w = reconcile(w, now, out);
    const u = P.advanceUi(w, now);
    w = withUi(w, u.ui);
    w = commands(w, u.commands, now, out);
    w = reconcile(w, now, out);
    return { world: w, effects: out };
}

export function setSettings(world, settings, now) {
    const out = [];
    let w = { queue: world.queue, ui: world.ui, settings: settings, tokens: world.tokens, env: world.env,
              pathChecker: world.pathChecker };
    const enabled = !(settings && settings.api && settings.api.enabled === false);
    if (enabled !== w.queue.apiEnabled) {
        const r = Q.setApiEnabled(w.queue, enabled, ctx(w, now));
        w = absorb(withQueue(w, r.state), r.effects, now, out);
    }
    w = reconcile(w, now, out);
    return { world: w, effects: out };
}

export function setTokens(world, tokens, now) {
    const out = [];
    const w = { queue: world.queue, ui: world.ui, settings: world.settings, tokens: tokens, env: world.env,
                pathChecker: world.pathChecker };
    return { world: reconcile(w, now, out), effects: out };
}

export function setEnvironment(world, env, now) {
    const out = [];
    const w = { queue: world.queue, ui: world.ui, settings: world.settings, tokens: world.tokens,
                env: Object.assign({}, world.env, env || {}), pathChecker: world.pathChecker };
    return { world: reconcile(w, now, out), effects: out };
}

// Replaces the environment without re-evaluating anything (used for the clock text, which only
// affects measured widths).
export function withEnvironment(world, env) {
    return { queue: world.queue, ui: world.ui, settings: world.settings, tokens: world.tokens,
             env: Object.assign({}, world.env, env || {}), pathChecker: world.pathChecker };
}

// GetCapabilities, the part the logic knows; the host adds maxPayloadBytes and features.
// `world` (optional) adds the features that depend on the settings: "pill-only" while the island
// keeps everything in the pill.
export function capabilities(world) {
    return {
        apiVersion: 1,
        maxActions: A.LIMITS.actions,
        kinds: A.KINDS.slice(),
        contentTypes: A.SLOT_TYPES.slice(),
        features: world && P.pillOnly(world) ? ["pill-only"] : []
    };
}

export function setPathChecker(world, checker) {
    return { queue: world.queue, ui: world.ui, settings: world.settings, tokens: world.tokens, env: world.env,
             pathChecker: checker || null };
}

// Restore or change the pause (until = 0 resumes).
export function setPaused(world, until, now) {
    return apiResult(world, Q.setPaused(world.queue, until, ctx(world, now)), now);
}

// ---------------------------------------------------------------------------------------------
// Outputs

function circleRecords(world, d) {
    if (P.pillOnly(world)) return [];                                    // no circles
    const qs = (world.settings && world.settings.queue) || {};
    const max = Math.max(1, Math.min(2, qs.maxCircles || 1));
    if (d.view === "minimal") return d.place.secondaries.slice(0, max);
    if (d.view === "hud") {
        const list = d.place.primary ? [d.place.primary].concat(d.place.secondaries) : d.place.secondaries.slice();
        return list.slice(0, max);
    }
    return [];
}

// GetState.
export function apiState(world, now) {
    const d = P.derive(world, now);
    const circles = circleRecords(world, d);
    return {
        view: d.view,
        primary: d.place.primary ? d.place.primary.id : "",
        secondary: circles.map(function (r) { return r.id; }),
        expanded: world.ui.card.mode !== "" && !P.pillOnly(world),
        pinned: world.ui.card.mode === "pinned" && !P.pillOnly(world),
        paused: d.paused,
        count: Q.ongoingCount(world.queue)
    };
}

function timersEnabled(world) {
    const s = world.settings && world.settings.sources;
    return !(s && s.timer && s.timer.enabled === false);
}

function buildCard(world, d, now) {
    const c = world.ui.card;
    const banner = world.ui.banner.id ? Q.find(world.queue, world.ui.banner.id) : null;
    const card = {
        mode: c.mode,
        type: c.type,
        id: c.id,
        layout: "standard",
        content: null,
        regions: { leading: [], center: [], trailing: [], bottom: [] },
        actions: [],
        overflow: 0,
        dismissAll: false,
        list: [],
        timers: [],
        banner: banner ? P.content(banner, world) : null,
        hud: d.hudInPlace ? P.content(d.hudInPlace, world) : null
    };
    if (c.type === "idle") {
        card.layout = "idle";
        if (timersEnabled(world)) {
            const s = world.settings && world.settings.sources;
            card.timers = (s && s.timer && Array.isArray(s.timer.quick)) ? s.timer.quick.slice() : [5, 15, 25];
        }
        return card;
    }
    if (c.type === "list") {
        card.layout = "list";
        card.list = d.place.candidates.map(function (r) {
            const x = P.content(r, world);
            return { id: r.id, kind: r.kind, title: x.title, subtitle: x.cardMasked ? "" : x.subtitle,
                     leading: x.leading, primary: r === d.place.primary };
        });
        card.dismissAll = world.queue.ongoing.length > 0;
        return card;
    }
    const rec = Q.find(world.queue, c.id);
    if (!rec) return card;
    const x = P.content(rec, world);
    const reg = P.cardRegions(rec, x);
    card.content = x;
    card.layout = reg.layout;
    card.regions = reg.regions;
    card.actions = x.actions;
    if (d.place.primary === rec) card.overflow = d.place.overflow;
    // With other activities, "Dismiss all" follows the card's own actions (not on media
    // cards, whose row is round transport buttons, nor when the row is already full)
    card.dismissAll = c.type === "activity" && world.queue.ongoing.length > 1 && reg.layout !== "media"
                      && card.actions.length < A.LIMITS.actions;
    return card;
}

// Content of the open card for the views: the activity's content plus its layout and regions.
function cardOutput(card) {
    if (!card || !card.content) return null;
    return Object.assign({}, card.content, {
        cardMode: card.mode,
        cardType: card.type,
        layout: card.layout,
        regions: card.regions,
        actions: card.actions,
        overflow: card.overflow,
        dismissAll: card.dismissAll
    });
}

// The presentation object (field list in IslandModel.qml).
export function present(world, now, measureFn) {
    const tokens = world.tokens;
    const env = world.env || {};
    const measure = measureFn || L.approxMeasure(tokens);
    const d = P.derive(world, now);
    const pill = P.pillOnly(world);
    const primary = d.place.primary ? P.content(d.place.primary, world) : null;
    // The actions of an activity that asks for an answer, as buttons inside the pill
    if (primary) primary.inline = pill ? P.inlineActions(d.place.primary, primary) : [];
    const transient = d.transient ? P.content(d.transient, world) : null;
    const hud = d.hudInPlace ? P.content(d.hudInPlace, world) : null;
    const circleRecs = circleRecords(world, d);
    const secondaries = circleRecs.map(function (r) { return P.content(r, world); });
    let card = null;
    let main;
    switch (d.view) {
    case "hidden":
        main = { width: 0, height: tokens.shape.height, radius: tokens.shape.radius, visible: false,
                 parts: { leading: 0, center: 0, trailing: 0, titleWidth: 0, showSubtitle: false } };
        break;
    case "idle":
        main = L.idleTarget(tokens, measure, env);
        break;
    case "hud":
        main = L.hudTarget(transient, tokens, measure, env, now);
        break;
    case "expanded":
        card = buildCard(world, d, now);
        main = L.cardTarget(card, tokens, measure, env);
        break;
    default: {
        const extra = hud ? 2 * Math.max(0, tokens.shape.height - 2 * tokens.shape.contentInset) : 0;
        main = L.compactTarget(primary, tokens, measure, env, now, tokens.compact.center, extra);
    }
    }
    main.visible = main.visible !== false && main.width > 0;
    main.topMargin = tokens.shape.attached ? 0 : tokens.shape.topMargin;
    main.squareTop = !!tokens.shape.attached;
    const circles = [];
    for (let i = 0; i < secondaries.length; i++) {
        const t = L.circleTarget(secondaries[i], tokens, measure, now);
        const side = i === 0 ? "right" : "left";
        const off = main.width / 2 + tokens.minimal.gap + t.width / 2;
        circles.push({ id: secondaries[i].id, side: side, width: t.width, height: t.height, radius: t.radius,
                       offset: side === "right" ? off : -off });
    }
    const privacySettings = (world.settings && world.settings.privacy) || {};
    const pv = env.privacy || {};
    const status = Object.assign({}, env.status || {}, {
        dots: privacySettings.dots !== false,
        mic: !!pv.microphone,
        camera: !!pv.camera,
        screen: !!pv.screen,
        dnd: !!env.dnd
    });
    const menuOpen = world.ui.menu.open;
    const banner = world.ui.banner.id ? Q.find(world.queue, world.ui.banner.id) : null;
    return {
        view: d.view,
        // "full", or "pill": nothing opens beside the pill, the queue is a count
        mode: pill ? "pill" : "full",
        queueCount: pill ? Math.max(0, d.place.candidates.length - 1) : 0,
        expandMode: pill ? "" : world.ui.card.mode,
        idleMode: tokens.idle.mode,
        paused: d.paused,
        pausedUntil: world.queue.pausedUntil,
        keyboard: (world.ui.card.mode === "pinned" || menuOpen) ? "onDemand" : "none",
        primary: primary,
        secondaries: secondaries,
        transient: transient,
        card: cardOutput(card),
        idleCard: !!card && card.type === "idle",
        idleTimers: card && card.type === "idle" ? card.timers : [],
        listCard: card && card.type === "list" ? card.list : null,
        overflow: d.place.overflow,
        // {total, dismissible, kept} of a bulk dismissal; `button`: the open card offers it
        dismissAll: Object.assign(Q.dismissAllCounts(world.queue), { button: !!card && card.dismissAll }),
        banner: banner ? P.content(banner, world) : null,
        hudInPlace: hud,
        menu: menuOpen ? { id: world.ui.menu.id, target: world.ui.menu.target, items: P.menuItems(world, d) } : null,
        status: status,
        main: main,
        circles: circles,
        clock: env.clock || null
    };
}
