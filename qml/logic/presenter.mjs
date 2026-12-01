// SPDX-License-Identifier: GPL-3.0-or-later
//
// Presenter: the per-screen UI state machine, the view
// derivation and the display-ready content of every visible activity. Pure module.
//
// The presenter never changes the queue itself. User events produce `commands` that engine.mjs
// applies to the queue (choose, swap, cycle, dismiss, pause, timer, freeze, resume) and
// `effects` for the host (action, settings, wheel).

import * as A from "./activity.mjs";
import * as Q from "./queue.mjs";

export const VIEWS = ["idle", "compact", "minimal", "expanded", "hud", "hidden"];
export const PAUSE_MS = 3600000;
export const WHEEL_STEP = 120;
export const WHEEL_RATE_MS = 150;
export const IDLE_TIMER_ACTION = "eyot.timer.start:";
// The confirmation of a bulk dismissal ignores clicks this soon after it opened (a double
// click on "Dismiss all" must not also confirm).
export const CONFIRM_GUARD_MS = 400;

// Glyph of each kind when an activity has neither image nor icon.
export const KIND_GLYPHS = {
    generic: "dot", media: "play", timer: "timer", progress: "dot", call: "bell", recording: "dot",
    privacy: "mic", navigation: "dot", notification: "bell", status: "dot", hud: "dot"
};

export function createUi() {
    return {
        pointer: { inside: false, target: "", id: "" },
        hoverStart: 0,
        leftAt: 0,
        card: { mode: "", type: "", id: "", until: 0 },
        banner: { id: "", until: 0 },
        menu: { open: false, id: "", target: "" },
        wheel: { accX: 0, accY: 0, lastStepAt: 0 }
    };
}

export function copyUi(ui) {
    return {
        pointer: Object.assign({}, ui.pointer),
        hoverStart: ui.hoverStart,
        leftAt: ui.leftAt,
        card: Object.assign({}, ui.card),
        banner: Object.assign({}, ui.banner),
        menu: Object.assign({}, ui.menu),
        wheel: Object.assign({}, ui.wheel)
    };
}

function noCard() {
    return { mode: "", type: "", id: "", until: 0 };
}

function mouse(world) {
    const m = (world.settings && world.settings.mouse) || {};
    return {
        hoverExpands: m.hoverExpands !== false,
        hoverDelay: m.hoverDelay !== undefined ? m.hoverDelay : 400,
        leaveGrace: m.leaveGrace !== undefined ? m.leaveGrace : 160,
        clickOpensCard: m.clickOpensCard !== false,
        wheel: m.wheel || "kind"
    };
}

function alertSeconds(world) {
    const t = (world.settings && world.settings.timeouts) || {};
    return t.alert !== undefined ? t.alert : 4;
}

// A HUD with a level (volume, brightness): in the pill-only mode it is drawn inside the pill of
// an activity; a HUD with only text (a layout, "Muted") takes the pill for a moment instead.
function hasLevel(t) {
    return typeof t.progress === "number" && t.progress >= 0;
}

// Pill only (settings presentation.mode "pill"): the island never opens a
// card, never splits circles off and never shows a HUD of its own beside an activity. Everything
// stays in the pill: HUDs as a level in its trailing part, flashes as a short change of its
// content, the queue as a count, and the actions of an activity that asks for an answer as
// buttons inside it (all actions also in the context menu).
export function pillOnly(world) {
    const p = world && world.settings && world.settings.presentation;
    return !!p && p.mode === "pill";
}

// Actions shown as buttons inside the pill in the pill-only mode: those of an activity that asks
// for an answer (critical, high or sticky; not media, whose pill has its own play zone, and not
// the host timer, whose buttons are in the menu). `c` is the activity's content.
export const INLINE_MAX = 3;
export function inlineActions(rec, c) {
    if (!rec || rec.transient || rec.kind === "media" || rec.hostTimer || rec.state === "ended") return [];
    if (!(rec.priority === "critical" || rec.priority === "high" || rec.sticky)) return [];
    return (c ? c.actions : rec.actions || []).slice(0, INLINE_MAX);
}

function idleMode(world) {
    return (world.tokens && world.tokens.idle && world.tokens.idle.mode) || "hidden";
}

export function queueContext(world, now) {
    return {
        now: now,
        settings: world.settings || {},
        env: world.env || {},
        ui: { cardOpen: world.ui.card.mode !== "", pointerInside: world.ui.pointer.inside },
        pathChecker: world.pathChecker || null
    };
}

// ---------------------------------------------------------------------------------------------
// View

// The shown transient, if it occupies the main pill (not drawn in place, allowed over fullscreen).
function transientInPill(world, place, now) {
    const t = world.queue.shown;
    if (!t) return null;
    const env = world.env || {};
    if (env.fullscreen) {
        const fs = (world.settings && world.settings.fullscreen) || {};
        if (!Q.matchesShowOver(t, fs.showOver)) return null;
    }
    if (Q.isHud(t)) {
        if (world.ui.card.mode !== "") return null;                      // in the card header
        if (place.primary && place.primary.priority === "critical") return null;  // in the trailing part
        if (place.primary && pillOnly(world) && hasLevel(t)) return null; // a level inside the pill
    }
    return t;
}

function hudInPlace(world, place) {
    const t = world.queue.shown;
    if (!t || !Q.isHud(t)) return null;
    if (world.ui.card.mode !== "") return t;
    if (place.primary && place.primary.priority === "critical") return t;
    if (place.primary && pillOnly(world) && hasLevel(t)) return t;
    return null;
}

// Derives {view, place, transient, hudInPlace, cardRecord}.
export function derive(world, now) {
    const ctx = queueContext(world, now);
    const place = Q.placement(world.queue, ctx);
    const env = world.env || {};
    const paused = Q.isPaused(world.queue, now);
    const transient = transientInPill(world, place, now);
    const card = world.ui.card;
    const pill = pillOnly(world);
    let view;
    if ((paused || env.fullscreen) && !place.primary && !transient) view = "hidden";
    else if (card.mode !== "" && !pill) view = "expanded";
    else if (transient) view = "hud";
    else if (place.secondaries.length && !pill) view = "minimal";
    else if (place.primary) view = "compact";
    else view = "idle";
    return { view: view, place: place, transient: transient, hudInPlace: hudInPlace(world, place), paused: paused };
}

// ---------------------------------------------------------------------------------------------
// Content

function slot(type, value, color) {
    return { type: type, value: value === undefined ? null : value, color: color || "auto" };
}

function leadingSlot(rec) {
    if (rec.leading) return rec.leading;
    if (rec.image) return slot("image", rec.image);
    if (rec.icon) return slot("icon", rec.icon);
    return slot("glyph", KIND_GLYPHS[rec.kind] || "dot");
}

// Status glyph of an ended activity; "dash" and "spinner" are host-only slot values.
function statusSlot(rec) {
    if (rec.state !== "ended") return null;
    if (rec.endStatus === "success") return slot("glyph", "check", "positive");
    if (rec.endStatus === "error") return slot("glyph", "cross", "negative");
    if (rec.endStatus === "cancelled") return slot("glyph", "dash", "dim");
    return null;
}

function trailingSlot(rec) {
    const st = statusSlot(rec);
    if (st) return st;
    if (rec.trailing) return rec.trailing;
    if (rec.countdown > 0) return slot("countdown", rec.countdown);
    if (rec.countup > 0) return slot("countup", rec.countup);
    if (rec.progress >= 0) return slot("ring", rec.progress);
    if (rec.indeterminate) return slot("spinner", null);
    return slot("none", null);
}

function minimalSlot(rec, trailing, leading) {
    const st = statusSlot(rec);
    if (st) return st;
    if (rec.minimal) return rec.minimal;
    if (trailing.type === "countdown" || trailing.type === "countup" || trailing.type === "ring") return trailing;
    return leading;
}

function hostTimerActions(rec) {
    const paused = rec.hostTimer && rec.hostTimer.paused;
    return [
        { id: Q.TIMER_ACTIONS.add, label: qsTr("+1 min"), icon: "", style: "default", toggled: false },
        { id: Q.TIMER_ACTIONS.toggle, label: paused ? qsTr("Resume") : qsTr("Pause"), icon: "", style: "toggle", toggled: !!paused },
        { id: Q.TIMER_ACTIONS.cancel, label: qsTr("Cancel"), icon: "", style: "destructive", toggled: false }
    ];
}

// Display-ready content of one record. `sharing`: the screen is being shared.
export function content(rec, world) {
    const env = world.env || {};
    const privacy = (world.settings && world.settings.privacy) || {};
    const hideWhileSharing = privacy.hidePrivateWhileSharing !== false;
    const leading = leadingSlot(rec);
    const trailing = trailingSlot(rec);
    const hostTimer = rec.hostTimer ? {
        paused: !!rec.hostTimer.paused,
        remaining: rec.hostTimer.paused ? rec.hostTimer.remaining : 0
    } : null;
    return {
        id: rec.id,
        kind: rec.kind,
        priority: rec.priority,
        state: rec.state,
        stale: rec.state === "stale",
        ended: rec.state === "ended",
        status: rec.endStatus || "",
        transient: !!rec.transient,
        builtin: A.isBuiltinCaller(rec.owner),
        expandable: !!rec.expandable,
        title: rec.title,
        subtitle: rec.subtitle,
        body: rec.body,
        icon: rec.icon,
        image: rec.image,
        accent: rec.accent,
        // A built-in HUD may go past 1 up to its `maximum` (volume over 100 %).
        progress: rec.maximum > 0 ? Math.min(rec.progress, rec.maximum) : Math.min(rec.progress, 1),
        maximum: rec.maximum > 0 ? rec.maximum : 1,
        position: rec.position || 0,
        length: rec.length || 0,
        indeterminate: rec.indeterminate,
        countdown: rec.countdown,
        countup: rec.countup,
        private: !!rec.private,
        // Private content shows the title only in compact, and in the card too while
        // the screen is shared or recorded.
        compactSubtitle: !rec.private,
        cardMasked: !!rec.private && hideWhileSharing && !!env.sharing,
        playing: !!rec.playing,
        timer: hostTimer,
        timerFinished: !!rec.timerFinished,
        nudge: rec.nudge || 0,
        leading: leading,
        trailing: trailing,
        minimal: minimalSlot(rec, trailing, leading),
        expanded: rec.expanded || null,
        actions: rec.hostTimer && rec.state !== "ended" ? hostTimerActions(rec) : (rec.actions || []).slice(),
        defaultAction: rec.defaultAction || ""
    };
}

function textSlot(value, role) {
    return { type: "text", value: value, color: role === "subtitle" || role === "body" ? "dim" : "auto", role: role };
}

// Regions of the expanded card: explicit regions override the derived ones.
export function cardRegions(rec, c) {
    const ex = rec.expanded || null;
    const layout = ex ? ex.layout : (rec.kind === "media" ? "media" : "standard");
    const masked = c.cardMasked;
    const r = { leading: null, center: null, trailing: null, bottom: null };
    if (layout === "list") {
        r.center = [];
    } else {
        r.leading = [c.leading.type === "glyph" || c.leading.type === "icon" || c.leading.type === "image"
                     ? c.leading : leadingSlot(rec)];
        r.center = [textSlot(c.title, "title")];
        if (c.subtitle && !masked) r.center.push(textSlot(c.subtitle, "subtitle"));
        if (layout === "standard") {
            const t = c.trailing;
            r.trailing = t.type === "none" ? [] : [t];
            r.bottom = [];
            if (c.body && !masked) r.bottom.push(textSlot(c.body, "body"));
            if (rec.progress >= 0) r.bottom.push(slot("progress", rec.progress));
        } else {
            r.trailing = [];
            r.bottom = rec.progress >= 0 ? [slot("progress", rec.progress)] : [];
        }
    }
    if (ex && !masked) {
        for (let i = 0; i < A.REGIONS.length; i++) {
            const name = A.REGIONS[i];
            if (ex[name]) r[name] = ex[name].slice();
        }
    }
    for (let i = 0; i < A.REGIONS.length; i++) if (!r[A.REGIONS[i]]) r[A.REGIONS[i]] = [];
    return { layout: layout, regions: r };
}

// ---------------------------------------------------------------------------------------------
// UI transitions

function cardOf(mode, type, id, until) {
    return { mode: mode, type: type, id: id || "", until: until || 0 };
}

function hovered(world, d) {
    // The activity under the pointer: {id, transient} or null.
    const p = world.ui.pointer;
    if (!p.inside) return null;
    if (p.target === "circle" && p.id) return { id: p.id, transient: false };
    if (p.target === "card" && world.ui.card.id) return { id: world.ui.card.id, transient: world.ui.card.type === "transient" };
    if (p.target === "pill") {
        if (d.view === "hud" && d.transient) return { id: d.transient.id, transient: true };
        if (d.place.primary) return { id: d.place.primary.id, transient: false };
    }
    return null;
}

// When a peek would open, or 0.
export function peekDue(world, now) {
    const ui = world.ui;
    const m = mouse(world);
    if (pillOnly(world)) return 0;                                       // no card
    if (!m.hoverExpands || !ui.pointer.inside || ui.card.mode !== "") return 0;
    if (ui.pointer.target !== "pill" && ui.pointer.target !== "circle") return 0;
    const d = derive(world, now);
    if (d.view === "compact" || d.view === "minimal") {
        if (ui.pointer.target === "circle" && !ui.pointer.id) return 0;
        return ui.hoverStart + m.hoverDelay;
    }
    if (d.view === "hud" && d.transient && d.transient.expandable && ui.pointer.target === "pill")
        return ui.hoverStart + m.hoverDelay;
    return 0;
}

// When a peek closes after the pointer left, or 0.
export function leaveDue(world) {
    const ui = world.ui;
    if (ui.card.mode !== "peek" || ui.pointer.inside || ui.leftAt <= 0) return 0;
    return ui.leftAt + mouse(world).leaveGrace;
}

// Applies time to the UI state: alert end, banner end, leave grace, peek opening.
// Each step sees the result of the previous one, so one call settles everything due at `now`.
export function advanceUi(world, now) {
    const ui = copyUi(world.ui);
    const view = function () {
        return { queue: world.queue, ui: ui, settings: world.settings, tokens: world.tokens, env: world.env };
    };
    if (ui.card.mode === "alert" && now >= ui.card.until) {
        // The pointer over the island turns the alert into a peek; otherwise it collapses.
        // (pill only: the hold of the alert ends)
        ui.card = ui.pointer.inside && !pillOnly(world) ? cardOf("peek", ui.card.type, ui.card.id) : noCard();
    }
    if (ui.banner.id && now >= ui.banner.until) ui.banner = { id: "", until: 0 };
    const leave = leaveDue(view());
    if (leave > 0 && now >= leave) ui.card = noCard();
    const due = peekDue(view(), now);
    if (due > 0 && now >= due) {
        const w = view();
        const h = hovered(w, derive(w, now));
        if (h) ui.card = cardOf("peek", h.transient ? "transient" : "activity", h.id);
    }
    return { ui: ui, commands: [], effects: [] };
}

// An accepted alert for `rec`.
export function applyAlert(world, rec, now) {
    const ui = copyUi(world.ui);
    const commands = [];
    const until = now + Math.round(alertSeconds(world) * 1000);
    if (pillOnly(world)) {
        // No card. The activity takes the pill at once and holds it for timeouts.alert:
        // the alert "card" stays in the UI state only as that hold (flashes wait as they do
        // behind a card, the view stays the pill)
        if (!rec.transient) commands.push({ op: "choose", id: rec.id });
        ui.card = cardOf("alert", "activity", rec.id, until);
        commands.push({ op: "preempt" });
        return { ui: ui, commands: commands, effects: [] };
    }
    const cardOpen = ui.card.mode !== "" && !(ui.card.mode === "alert" && ui.card.id === rec.id);
    if (cardOpen) {
        if (rec.priority === "critical") ui.banner = { id: rec.id, until: until };
    } else {
        ui.card = cardOf("alert", "activity", rec.id, until);
        commands.push({ op: "preempt" });
    }
    return { ui: ui, commands: commands, effects: [] };
}

function listenersOf(rec) {
    return rec ? rec.listeners.slice() : [];
}

function actionEffect(rec, actionId) {
    return { type: "action", id: rec.id, actionId: actionId, listeners: listenersOf(rec) };
}

function find(world, id) {
    return id ? Q.find(world.queue, id) : null;
}

function timersEnabled(world) {
    const s = world.settings && world.settings.sources;
    return !(s && s.timer && s.timer.enabled === false);
}

function quickTimers(world) {
    const s = world.settings && world.settings.sources;
    return (s && s.timer && Array.isArray(s.timer.quick)) ? s.timer.quick.slice() : [5, 15, 25];
}

function togglePinned(ui, type, id) {
    if (ui.card.mode === "pinned" && ui.card.id === id && ui.card.type === type) ui.card = noCard();
    else ui.card = cardOf("pinned", type, id);
}

function wheelSteps(ui, event, now, horizontal) {
    // Accumulate 120 units per step (angle or pixel delta).
    const ad = event.angleDelta || {};
    const pd = event.pixelDelta || {};
    let dx = ad.x || pd.x || event.deltaX || 0;
    let dy = ad.y || pd.y || event.deltaY || 0;
    if (event.shift) {
        dx = dx || dy;
        dy = 0;
    }
    ui.wheel.accX += dx;
    ui.wheel.accY += dy;
    const sx = ui.wheel.accX >= 0 ? Math.floor(ui.wheel.accX / WHEEL_STEP) : -Math.floor(-ui.wheel.accX / WHEEL_STEP);
    const sy = ui.wheel.accY >= 0 ? Math.floor(ui.wheel.accY / WHEEL_STEP) : -Math.floor(-ui.wheel.accY / WHEEL_STEP);
    ui.wheel.accX -= sx * WHEEL_STEP;
    ui.wheel.accY -= sy * WHEEL_STEP;
    return { x: sx, y: sy };
}

function rateOk(ui, now) {
    if (ui.wheel.lastStepAt > 0 && now - ui.wheel.lastStepAt < WHEEL_RATE_MS) return false;
    ui.wheel.lastStepAt = now;
    return true;
}

// Kind wheel handler: media → the media source; host-managed timer → ±1 min.
function kindWheel(world, rec, steps, commands, effects) {
    if (!rec) return false;
    if (rec.hostTimer && rec.state !== "ended") {
        commands.push({ op: "timer", id: rec.id, cmd: "wheel", steps: steps });
        return true;
    }
    if (rec.kind === "media" && A.isBuiltinCaller(rec.owner)) {
        effects.push({ type: "wheel", id: rec.id, steps: steps, listeners: listenersOf(rec) });
        return true;
    }
    return false;
}

// Runs action `actionId` of `rec`: the host timer's own buttons, a built-in source's ids, or one
// of the ids a client declared.
function runAction(rec, actionId, commands, effects) {
    if (rec.hostTimer && rec.state !== "ended") {
        if (actionId === Q.TIMER_ACTIONS.add) commands.push({ op: "timer", id: rec.id, cmd: "add" });
        else if (actionId === Q.TIMER_ACTIONS.toggle) commands.push({ op: "timer", id: rec.id, cmd: "toggle" });
        else if (actionId === Q.TIMER_ACTIONS.cancel) commands.push({ op: "timer", id: rec.id, cmd: "cancel" });
        return;
    }
    // A built-in source handles its own action ids (e.g. media `raise`, `seek:<0..1>`),
    // so any well-formed id goes through; clients only get the ids they declared.
    if (A.isBuiltinCaller(rec.owner)) {
        if (A.isValidId(actionId, A.LIMITS.actionIdLength)) effects.push(actionEffect(rec, actionId));
        return;
    }
    for (let i = 0; i < rec.actions.length; i++)
        if (rec.actions[i].id === actionId) effects.push(actionEffect(rec, actionId));
}

// Closes every unprotected activity; protected ones need the confirmation that opens in the
// menu (or `force`, the confirmation itself).
function requestDismissAll(world, ui, commands, force, target, now) {
    if (force) {
        commands.push({ op: "dismissAll", force: true });
        return;
    }
    const c = Q.dismissAllCounts(world.queue);
    if (c.dismissible > 0) commands.push({ op: "dismissAll", force: false });
    if (c.kept > 0) ui.menu = { open: true, id: "", target: target, confirm: c.kept, since: now };
}

// Handles one pointer or keyboard event. Returns {ui, commands, effects}.
//   hover      {target: "pill"|"circle"|"card"|"menu", id?}
//   leave      {}
//   click      {button: "left"|"middle", target: "pill"|"circle"|"card"|"outside", id?, zone?}
//              zone "overflow" on the card opens the list card; zone "count" on the pill shows the
//              next activity (pill-only mode)
//   rightClick {target, id?}             context menu
//   menu       {item: "dismiss"|"dismissAll"|"dismissAllConfirm"|"cancel"|"swap"|"pause"|"settings"|
//                     "action"|"next", id?, actionId?}   ("action", "next": pill-only mode)
//   action     {id, actionId}            a card button
//   select     {id}                      a row of the list card
//   dismiss    {id}
//   dismissAll {target?, force?}         Every ongoing activity; protected ones (critical,
//              sticky) stay and a confirmation opens in the menu below `target`, unless `force`
//   activate   {id}                      a click on the body of that activity wherever it is
//              drawn: a transient is dismissed (or its card opens if expandable), an ongoing
//              activity sends its defaultAction or opens its card (accessibility, Debug hook)
//   wheel      {target, id?, angleDelta: {x, y}, pixelDelta: {x, y}, shift}
//   key        {key: "Escape"}
//   focusOut   {}
export function handleUser(world, event, now) {
    const ui = copyUi(world.ui);
    const commands = [];
    const effects = [];
    const out = function () { return { ui: ui, commands: commands, effects: effects }; };
    if (!event || typeof event.type !== "string") return out();
    const d = derive(world, now);
    const m = mouse(world);
    const type = event.type;

    if (type === "hover") {
        const target = event.target || "pill";
        const id = event.id || "";
        if (!ui.pointer.inside || ui.pointer.target !== target || ui.pointer.id !== id) ui.hoverStart = now;
        if (!ui.pointer.inside) commands.push({ op: "freeze" });
        ui.pointer = { inside: true, target: target, id: id };
        ui.leftAt = 0;
        return out();
    }
    if (type === "leave") {
        if (ui.pointer.inside) commands.push({ op: "resume" });
        ui.pointer = { inside: false, target: "", id: "" };
        ui.leftAt = now;
        return out();
    }
    if (type === "key") {
        if (event.key === "Escape") {
            if (ui.menu.open) ui.menu = { open: false, id: "", target: "" };
            else if (ui.card.mode === "pinned") ui.card = noCard();
        }
        return out();
    }
    if (type === "focusOut") {
        ui.menu = { open: false, id: "", target: "" };
        if (ui.card.mode === "pinned") ui.card = noCard();
        return out();
    }
    if (type === "rightClick") {
        const h = event.id ? { id: event.id } : hovered(world, d);
        ui.menu = { open: true, id: h ? h.id : (d.place.primary ? d.place.primary.id : ""), target: event.target || "pill" };
        return out();
    }
    if (type === "menu") {
        const was = ui.menu;
        ui.menu = { open: false, id: "", target: "" };
        if (event.item === "dismissAllConfirm") {
            if (!was.confirm) return out();
            if (now - (was.since || 0) < CONFIRM_GUARD_MS) ui.menu = was;          // guard
            else commands.push({ op: "dismissAll", force: true });
            return out();
        }
        if (event.item === "dismissAll") requestDismissAll(world, ui, commands, false, was.target || "pill", now);
        else if (event.item === "dismiss" && event.id) commands.push({ op: "dismiss", id: event.id });
        else if (event.item === "action" && event.id) {
            const rec = find(world, event.id);
            if (rec) runAction(rec, String(event.actionId || ""), commands, effects);
        }
        else if (event.item === "next") commands.push({ op: "cycle", dir: 1 });
        else if (event.item === "swap") commands.push({ op: "swap" });
        else if (event.item === "pause") commands.push({ op: "pause", until: now + PAUSE_MS });
        else if (event.item === "settings") effects.push({ type: "settings" });
        return out();
    }
    if (type === "dismiss") {
        if (event.id) commands.push({ op: "dismiss", id: event.id });
        return out();
    }
    if (type === "dismissAll") {
        requestDismissAll(world, ui, commands, event.force === true, event.target || "card", now);
        return out();
    }
    if (type === "activate") {
        const rec = find(world, event.id);
        if (!rec) return out();
        const pill = pillOnly(world);
        if (rec.transient) {
            if (rec.expandable && !pill) ui.card = cardOf("pinned", "transient", rec.id);
            else commands.push({ op: "dismiss", id: rec.id });
        } else if (rec.defaultAction) {
            effects.push(actionEffect(rec, rec.defaultAction));
        } else if (!pill) {
            ui.card = cardOf("pinned", "activity", rec.id);
        }
        return out();
    }
    if (type === "select") {
        if (find(world, event.id)) {
            commands.push({ op: "choose", id: event.id });
            ui.card = cardOf("pinned", "activity", event.id);
        }
        return out();
    }
    if (type === "action") {
        const actionId = event.actionId || "";
        if (actionId.indexOf(IDLE_TIMER_ACTION) === 0) {
            const minutes = Number(actionId.substr(IDLE_TIMER_ACTION.length));
            if (minutes > 0 && timersEnabled(world)) commands.push({ op: "startTimer", minutes: minutes });
            ui.card = noCard();
            return out();
        }
        const rec = find(world, event.id);
        if (rec) runAction(rec, actionId, commands, effects);
        return out();
    }
    if (type === "click") {
        const button = event.button || "left";
        const target = event.target || "pill";
        if (ui.menu.open) {
            ui.menu = { open: false, id: "", target: "" };
            if (target === "outside") return out();
        }
        if (target === "outside") {
            if (ui.card.mode === "pinned") ui.card = noCard();
            return out();
        }
        if (pillOnly(world)) {
            // Nothing opens; a shown transient ends, the count shows the next activity,
            // the body runs the defaultAction (buttons inside the pill send `action` events)
            if (d.view === "hud" && target === "pill" && d.transient) {
                if (button !== "middle") commands.push({ op: "dismiss", id: d.transient.id });
                return out();
            }
            if (event.zone === "count") {
                if (rateOk(ui, now)) commands.push({ op: "cycle", dir: 1 });
                return out();
            }
            const rec = d.place.primary;
            if (d.view === "compact" && rec && button === "left" && rec.defaultAction)
                effects.push(actionEffect(rec, rec.defaultAction));
            return out();
        }
        if (d.view === "expanded" && target === "card") {
            const c = ui.card;
            if (event.zone === "overflow") {
                ui.card = cardOf("pinned", "list", "");
                return out();
            }
            if (c.type === "idle" || c.type === "list") {
                if (button === "middle" || c.mode === "pinned") ui.card = noCard();
                else ui.card = cardOf("pinned", c.type, c.id);
                return out();
            }
            const rec = find(world, c.id);
            if (button === "middle") {
                ui.card = c.mode === "pinned" ? noCard() : cardOf("pinned", c.type, c.id);
                return out();
            }
            if (rec && rec.defaultAction && !rec.transient) {
                effects.push(actionEffect(rec, rec.defaultAction));
                return out();
            }
            ui.card = c.mode === "pinned" ? noCard() : cardOf("pinned", c.type, c.id);
            return out();
        }
        if (d.view === "idle") {
            if (idleMode(world) === "hidden") return out();
            const idleCard = world.tokens && world.tokens.idle ? world.tokens.idle.card !== false : true;
            if (idleCard) togglePinned(ui, "idle", "");
            return out();
        }
        if (d.view === "hud" && target === "pill" && d.transient) {
            if (button === "middle") return out();
            if (d.transient.expandable) ui.card = cardOf("pinned", "transient", d.transient.id);
            else commands.push({ op: "dismiss", id: d.transient.id });           // ends it
            return out();
        }
        if (target === "circle" && event.id) {
            const rec = find(world, event.id);
            if (!rec) return out();
            if (button === "middle") ui.card = cardOf("pinned", "activity", rec.id);
            else commands.push({ op: "choose", id: rec.id });                   // swap
            return out();
        }
        if ((d.view === "compact" || d.view === "minimal") && d.place.primary) {
            const rec = d.place.primary;
            if (button === "middle") {
                togglePinned(ui, "activity", rec.id);
                return out();
            }
            if (rec.defaultAction) {
                effects.push(actionEffect(rec, rec.defaultAction));
                return out();
            }
            if (m.clickOpensCard) ui.card = cardOf("pinned", "activity", rec.id);
            return out();
        }
        return out();
    }
    if (type === "wheel") {
        const steps = wheelSteps(ui, event, now);
        const target = event.target || "pill";
        if (d.view === "idle" || d.view === "hidden") return out();
        if (steps.x !== 0) {
            if ((d.view === "compact" || d.view === "minimal") && (target === "pill" || target === "circle") &&
                rateOk(ui, now))
                commands.push({ op: "swap" });
        }
        if (steps.y === 0) return out();
        if (d.view === "hud") return out();
        if (d.view === "expanded") {
            if (m.wheel === "none") return out();
            kindWheel(world, find(world, ui.card.id), steps.y, commands, effects);
            return out();
        }
        if (m.wheel === "none") return out();
        if (target === "pill" && m.wheel === "kind" &&
            kindWheel(world, d.place.primary, steps.y, commands, effects)) return out();
        if (rateOk(ui, now)) commands.push({ op: "cycle", dir: steps.y > 0 ? 1 : -1 });
        return out();
    }
    return out();
}

// Keeps the UI state consistent with the queue: closes cards whose activity is gone or whose
// transient left; drops a stale menu or banner. Returns the new ui.
export function reconcileUi(world, now) {
    const ui = copyUi(world.ui);
    if (pillOnly(world)) {
        // No card; an alert's hold of the pill (applyAlert) stays until it ends
        if (ui.card.mode !== "alert") ui.card = noCard();
        ui.banner = { id: "", until: 0 };
    }
    const c = ui.card;
    if (c.mode !== "") {
        if (c.type === "activity") {
            const rec = Q.find(world.queue, c.id);
            if (!rec || rec.transient) ui.card = noCard();
        } else if (c.type === "transient") {
            if (!world.queue.shown || world.queue.shown.id !== c.id) ui.card = noCard();
        } else if (c.type === "list") {
            if (Q.placement(world.queue, queueContext(world, now)).candidates.length < 2) ui.card = noCard();
        }
    }
    if (ui.banner.id && !Q.find(world.queue, ui.banner.id)) ui.banner = { id: "", until: 0 };
    if (ui.menu.open && ui.menu.id && !Q.find(world.queue, ui.menu.id)) ui.menu = { open: false, id: "", target: "" };
    if (ui.menu.open && ui.menu.confirm && Q.dismissAllCounts(world.queue).kept === 0)
        ui.menu = { open: false, id: "", target: "" };
    return ui;
}

// ---------------------------------------------------------------------------------------------
// Context menu

// The views translate labels again by item id (`title`, `count` are the arguments).
export function menuItems(world, d) {
    const items = [];
    if (world.ui.menu.confirm) {
        // What a bulk dismissal kept, closed only on this confirmation
        const kept = Q.dismissAllCounts(world.queue).kept;
        items.push({ id: "dismissAllConfirm", label: qsTr("Also dismiss %n important", "", kept), target: "", count: kept });
        items.push({ id: "cancel", label: qsTr("Keep them"), target: "" });
        return items;
    }
    const id = world.ui.menu.id;
    const rec = id ? Q.find(world.queue, id) : null;
    if (rec) items.push({ id: "dismiss", label: qsTr("Dismiss “%1”").arg(rec.title || rec.id), target: rec.id,
                          title: rec.title || rec.id });
    const pill = pillOnly(world);
    if (pill && rec) {
        // Every action of the activity stays reachable without its card
        const acts = content(rec, world).actions.slice(0, A.LIMITS.actions);
        for (let i = 0; i < acts.length; i++)
            items.push({ id: "action", actionId: acts[i].id, label: acts[i].label || acts[i].id, target: rec.id,
                         toggled: !!acts[i].toggled });
    }
    if (world.queue.ongoing.length > 1) items.push({ id: "dismissAll", label: qsTr("Dismiss all"), target: "" });
    if (d.view === "minimal") items.push({ id: "swap", label: qsTr("Swap with circle"), target: "" });
    if (pill && d.place.candidates.length > 1) items.push({ id: "next", label: qsTr("Next activity"), target: "" });
    items.push({ id: "pause", label: qsTr("Hide for 1 hour"), target: "" });
    items.push({ id: "settings", label: qsTr("Settings…"), target: "" });
    return items;
}

// ---------------------------------------------------------------------------------------------
// Countdown text — shared with the views.

function pad2(n) {
    return n < 10 ? "0" + n : "" + n;
}

// "m:ss" below one hour, "h:mm:ss" from one hour. `ms` ≥ 0.
export function formatDuration(ms) {
    const total = Math.max(0, Math.ceil(ms / 1000));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    return h > 0 ? h + ":" + pad2(m) + ":" + pad2(s) : m + ":" + pad2(s);
}

// Short form for the circle: "25m" (minutes, rounded up) or "45s" below one minute.
export function formatShort(ms) {
    const r = Math.max(0, ms);
    if (r > 59000) return Math.ceil(r / 60000) + "m";
    return Math.ceil(r / 1000) + "s";
}

// Elapsed time of a countup: "m:ss" / "h:mm:ss", rounded down.
export function formatElapsed(ms) {
    const total = Math.max(0, Math.floor(ms / 1000));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    return h > 0 ? h + ":" + pad2(m) + ":" + pad2(s) : m + ":" + pad2(s);
}
