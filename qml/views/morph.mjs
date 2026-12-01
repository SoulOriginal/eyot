// SPDX-License-Identifier: GPL-3.0-or-later
//
// The morph of the main shape: width, height and radius move together on
// one progress spring, so a pill opening into a card (or a card closing into a pill) never
// runs its dimensions out of step. A morph is {from, to, p0, p1}: the shape is `from` while the
// progress spring is at p0 and `to` at p1; between them width and height blend linearly (and
// overshoot with the spring), the radius follows the same progress with a lag (radiusAt).
// Pure functions, no QML.

/** Progress of morph `m` (0 at p0, 1 at p1) for the spring value p; unclamped. */
export function progress(m, p) {
    const span = m.p1 - m.p0;
    return Math.abs(span) < 1e-9 ? 1 : (p - m.p0) / span;
}

/** Width, height or offset (key "w", "h" or "dx") of morph `m` at progress q. */
export function sizeAt(m, key, q) {
    const a = Number(m.from[key]) || 0;
    const b = Number(m.to[key]) || 0;
    return a + (b - a) * q;
}

/**
 * Radius at progress q of a morph from r0 to r1. The corners round up after the size has
 * grown (q²) and sharpen before it has shrunk (the same path played backwards), so a pill
 * that opens into a tall card leaves the capsule at once instead of staying one all the way.
 * The radius never runs ahead of the linear blend, so it stays within half the blended height
 * and width when both ends do; it moves one way only, starts with no jump (q = 0 gives r0)
 * and holds r1 while the size overshoots (q is clamped to 0..1).
 */
export function radiusAt(r0, r1, q) {
    const t = Math.max(0, Math.min(1, q));
    const e = r1 >= r0 ? t * t : t * (2 - t);
    return r0 + (r1 - r0) * e;
}

/**
 * The shape {w, h, r, dx} of morph `m` at progress q (radius before clamping to the size). `dx`,
 * the shape's centre relative to the island's centre, moves with the size; a shape
 * without it is centred (0).
 */
export function shapeAt(m, q) {
    return { w: sizeAt(m, "w", q), h: sizeAt(m, "h", q), r: radiusAt(m.from.r, m.to.r, q),
             dx: sizeAt(m, "dx", q) };
}

/** True when two shapes {w, h, r, dx} differ by less than `eps` in every dimension. */
export function sameShape(a, b, eps) {
    const e = eps > 0 ? eps : 1e-6;
    return Math.abs(a.w - b.w) < e && Math.abs(a.h - b.h) < e && Math.abs(a.r - b.r) < e
        && Math.abs((Number(a.dx) || 0) - (Number(b.dx) || 0)) < e;
}

/**
 * A new target for the shape. `m` is the current morph, `p` the spring value now,
 * `running` whether the spring moves, `current` the shape shown now and `target` the new rest
 * shape. Returns {morph, p, restart} where `p` is where the progress spring goes (the morph
 * always starts at the spring value now, so nothing jumps):
 *   from rest: a fresh morph from the current shape over one unit of the spring;
 *   in flight: the new morph starts at the current spring value, and its span on the spring is
 *   chosen so that the shape keeps the velocity it had (the least-squares fit of the old
 *   velocity of width and height onto the new direction): the spring keeps its own
 *   velocity, and a new span L maps it onto the new motion. When the new motion is across or
 *   against nothing the old one moved, it starts from rest instead (`restart` true).
 */
export function retarget(m, p, running, current, target) {
    const fresh = { morph: { from: current, to: target, p0: p, p1: p + 1 }, p: p + 1, restart: true };
    if (!running)
        return fresh;
    const span = m.p1 - m.p0;
    if (Math.abs(span) < 1e-9)
        return fresh;
    // old slopes (shape units per unit of spring value) and the new spans
    const sw = (m.to.w - m.from.w) / span, sh = (m.to.h - m.from.h) / span;
    const dw = target.w - current.w, dh = target.h - current.h;
    const dot = dw * sw + dh * sh;
    const len2 = dw * dw + dh * dh;
    if (len2 < 1e-12 || Math.abs(dot) < 1e-9)
        return fresh;
    const L = len2 / dot;
    if (!isFinite(L) || Math.abs(L) < 1e-6 || Math.abs(L) > 1e6)
        return fresh;
    return { morph: { from: current, to: target, p0: p, p1: p + L }, p: p + L, restart: false };
}

/**
 * Dissolve timings of a card morph: `base` = Motion.dissolve(...) for the
 * curves, scale and blur; `durationMs` the perceptual length of the shape's motion; `roomMs`
 * when the shape first has room for the incoming content. The outgoing content leaves within
 * the first third, the incoming one comes in over the last two thirds and never before the
 * shape has room for it.
 */
export function cardDissolve(base, durationMs, roomMs) {
    const third = Math.max(1, Math.round(durationMs / 3));
    const outMs = third;
    const inMs = Math.max(1, Math.round(durationMs * 2 / 3));
    const delayMs = Math.max(third, Math.round(Math.max(0, roomMs)));
    return Object.assign({}, base, {
        outMs: outMs,
        inMs: inMs,
        delayMs: delayMs,
        outCurve: Object.assign({}, base.outCurve, { duration: outMs }),
        inCurve: Object.assign({}, base.inCurve, { duration: inMs })
    });
}

/**
 * Fraction of a growing morph after which content laid out for the target shape, coming in at
 * `scale` about its top centre, fits in the shape: 0 when the shape is already big enough.
 * `inset` {w, h} is the empty margin the content keeps inside the target (both sides, bottom).
 */
export function roomFraction(current, target, scale, inset) {
    const s = Math.max(0, Math.min(1, scale));
    const pad = inset || { w: 0, h: 0 };
    let f = 0;
    for (const key of ["w", "h"]) {
        const need = target[key] * s - Math.max(0, pad[key] || 0);
        const span = target[key] - current[key];
        if (span > 1e-6 && need > current[key])
            f = Math.max(f, (need - current[key]) / span);
    }
    return Math.max(0, Math.min(1, f));
}
