// SPDX-License-Identifier: GPL-3.0-or-later
//
// Deadlines: the single nearest point in time at which the island's state
// can change by itself, and the next time a visible countdown text changes. The wrapper arms ONE
// non-repeating Timer to the earlier of the two; nothing ticks. Pure module.

import * as Q from "./queue.mjs";
import * as P from "./presenter.mjs";

function earliest(list) {
    let best = 0;
    for (let i = 0; i < list.length; i++) {
        const at = list[i];
        if (at > 0 && (best === 0 || at < best)) best = at;
    }
    return best;
}

// The nearest state deadline (absolute ms) or 0: activity lifetimes, transients, the wait limit,
// pause end (queue), hover delay, leave grace, alert and banner end (UI), and the date change
// while the three-part idle capsule shows the date.
export function nextDeadline(world, now) {
    const list = [];
    list.push(Q.nextDeadline(world.queue, P.queueContext(world, now)));
    list.push(P.peekDue(world, now));
    list.push(P.leaveDue(world));
    if (world.ui.card.mode === "alert") list.push(world.ui.card.until);
    if (world.ui.banner.id) list.push(world.ui.banner.until);
    const env = world.env || {};
    if (env.clock && env.clock.nextDateChange > 0) {
        const tokens = world.tokens || {};
        if (tokens.idle && (tokens.idle.mode === "threePart") && P.derive(world, now).view === "idle")
            list.push(env.clock.nextDateChange);
    }
    return earliest(list);
}

// Next change of a countdown text: "m:ss" (seconds, rounded up) or the short circle form.
export function nextCountdownChange(target, now, short) {
    const r = target - now;
    if (r <= 0) return 0;
    if (short && r > 59000) {
        const k = Math.ceil(r / 60000);
        return Math.min(target - (k - 1) * 60000, target - 59000);
    }
    const k = Math.ceil(r / 1000);
    return target - (k - 1) * 1000;
}

// Next change of a countup text (whole seconds elapsed).
export function nextCountupChange(start, now) {
    const e = now - start;
    if (e < 0) return start;
    return start + (Math.floor(e / 1000) + 1) * 1000;
}

function slotChange(slot, now, short, frozen) {
    if (!slot || frozen) return 0;
    if (slot.type === "countdown") return nextCountdownChange(slot.value, now, short);
    if (slot.type === "countup") return nextCountupChange(slot.value, now);
    return 0;
}

function contentChanges(c, now, list, short) {
    if (!c) return;
    const frozen = !!(c.timer && c.timer.paused);
    if (short) {
        list.push(slotChange(c.minimal, now, true, frozen));
        return;
    }
    list.push(slotChange(c.leading, now, false, frozen));
    list.push(slotChange(c.trailing, now, false, frozen));
}

// The next time a visible countdown or countup text changes (absolute ms), or 0. Countdown text
// updates once per second only while visible; the circle shows minutes until the
// last minute.
export function nextDisplayTick(presentation, now) {
    const p = presentation;
    if (!p || p.view === "hidden" || p.view === "idle") return 0;
    const list = [];
    if (p.view === "compact" || p.view === "minimal") contentChanges(p.primary, now, list, false);
    if (p.view === "hud") contentChanges(p.transient, now, list, false);
    if (p.hudInPlace) contentChanges(p.hudInPlace, now, list, false);
    for (let i = 0; i < (p.secondaries || []).length; i++) contentChanges(p.secondaries[i], now, list, true);
    if (p.banner) contentChanges(p.banner, now, list, false);
    if (p.view === "expanded" && p.card) {
        const frozen = !!(p.card.timer && p.card.timer.paused);
        const regions = p.card.regions || {};
        const names = ["leading", "center", "trailing", "bottom"];
        for (let i = 0; i < names.length; i++) {
            const slots = regions[names[i]] || [];
            for (let j = 0; j < slots.length; j++) list.push(slotChange(slots[j], now, false, frozen));
        }
    }
    return earliest(list);
}
