// SPDX-License-Identifier: GPL-3.0-or-later
//
// Finished host-managed timers in a presentation. Pure module.

export const MAX_REMEMBERED = 32;

function collect(p) {
    const out = [];
    if (!p) return out;
    const push = function (a) {
        if (a && typeof a === "object" && a.timerFinished === true && typeof a.id === "string") out.push(a.id);
    };
    push(p.primary);
    push(p.transient);
    push(p.card);
    if (Array.isArray(p.secondaries)) p.secondaries.forEach(push);
    return out;
}

// Ids of finished timers in the presentation that are not in `announced`.
export function newlyFinished(presentation, announced) {
    const seen = announced || [];
    const out = [];
    collect(presentation).forEach(function (id) {
        if (seen.indexOf(id) < 0 && out.indexOf(id) < 0) out.push(id);
    });
    return out;
}

export function remember(announced, ids) {
    const all = (announced || []).concat(ids);
    return all.slice(Math.max(0, all.length - MAX_REMEMBERED));
}
