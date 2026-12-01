// SPDX-License-Identifier: GPL-3.0-or-later
//
// Damped spring: analytic solution, settle time and a multi-segment cubic Bezier fit that
// Qt Quick can play natively as Easing.BezierSpline.
//
// Pure module: no Qt imports, no clock, no global state except the curve cache.
//
// Normalised model. Progress y goes from 0 (start value) to 1 (target). The displacement
// u = y - 1 obeys u'' + c u' + k u = 0 with mass 1, u(0) = -1 and u'(0) = v0, where v0 is the
// initial velocity in spans per second (positive = towards the target). A spring is described
// by its perceptual duration d and bounce b (b >= 0):
//
//     k = (2 pi / d)^2      zeta = 1 - b      c = 4 pi zeta / d      omega = 2 pi / d

/** Settle threshold: the motion is over when |y - 1| < 0.1 % of the span. */
export const SETTLE_EPSILON = 0.001;

/** Maximum fit error, in spans. */
export const FIT_TOLERANCE = 0.005;

/**
 * Most cubic segments one Easing.BezierSpline may have. Qt's BezierSpline easing (QEasingCurve
 * in Qt 6.11 and 6.12) keeps its segments in tables of ten entries and writes past them for a
 * longer list when the curve is first evaluated, corrupting the heap (a crash in a later free).
 * A fit therefore never has more segments than this.
 */
export const MAX_SEGMENTS = 10;

/**
 * Most pieces of one spring (fitChunks): Qt curves of at most MAX_SEGMENTS segments played one
 * after another. Eight pieces keep every spring the settings allow within FIT_TOLERANCE from
 * rest and for retarget velocities up to 40 spans per second.
 */
export const MAX_PIECES = 8;

const TWO_PI = 2 * Math.PI;

/**
 * Physical constants of a spring from its perceptual duration (s) and bounce.
 * Negative bounce (over-damped) uses zeta = 1 / (1 + b).
 */
export function springParams(duration, bounce) {
    const d = Math.max(0.01, Number(duration) || 0.5);
    const b = Math.max(-0.95, Math.min(0.95, Number(bounce) || 0));
    const zeta = b >= 0 ? 1 - b : 1 / (1 + b);
    const omega = TWO_PI / d;
    return {
        duration: d,
        bounce: b,
        zeta: zeta,
        omega: omega,
        k: omega * omega,
        c: 2 * zeta * omega
    };
}

/**
 * Displacement u(t) = y(t) - 1 and its velocity u'(t) for u(0) = -1, u'(0) = v0.
 * Returns {u, v}.
 */
export function displacement(p, v0, t) {
    const u0 = -1;
    const w = p.omega;
    const z = p.zeta;
    if (Math.abs(z - 1) < 1e-9) {
        // critically damped: u = (u0 + (v0 + w u0) t) e^(-w t)
        const b = v0 + w * u0;
        const e = Math.exp(-w * t);
        return {
            u: (u0 + b * t) * e,
            v: (b - w * (u0 + b * t)) * e
        };
    }
    if (z < 1) {
        const wd = w * Math.sqrt(1 - z * z);
        const a = z * w;
        const bcoef = (v0 + a * u0) / wd;
        const e = Math.exp(-a * t);
        const cs = Math.cos(wd * t);
        const sn = Math.sin(wd * t);
        const u = e * (u0 * cs + bcoef * sn);
        const v = e * ((bcoef * wd - a * u0) * cs - (u0 * wd + a * bcoef) * sn);
        return { u: u, v: v };
    }
    // over-damped: u = A e^(r1 t) + B e^(r2 t)
    const s = Math.sqrt(z * z - 1);
    const r1 = -w * (z - s);
    const r2 = -w * (z + s);
    const B = (v0 - r1 * u0) / (r2 - r1);
    const A = u0 - B;
    const e1 = Math.exp(r1 * t);
    const e2 = Math.exp(r2 * t);
    return { u: A * e1 + B * e2, v: A * r1 * e1 + B * r2 * e2 };
}

/** Normalised progress y(t) (0 at the start, 1 at the target). */
export function progressAt(p, v0, t) {
    return 1 + displacement(p, v0, t).u;
}

/**
 * Settle time: the first time after which |u| stays below eps.
 * Under-damped springs use the decay envelope; critically and over-damped springs have at
 * most one extremum after a zero crossing, so the last crossing of eps is found numerically.
 */
export function settleTime(p, v0, eps) {
    const e = eps === undefined ? SETTLE_EPSILON : eps;
    const u0 = -1;
    if (p.zeta < 1 - 1e-9) {
        const a = p.zeta * p.omega;
        const wd = p.omega * Math.sqrt(1 - p.zeta * p.zeta);
        const amp = Math.sqrt(u0 * u0 + Math.pow((v0 + a * u0) / wd, 2));
        return Math.max(0, Math.log(amp / e) / a);
    }
    // scan forward in coarse steps to the point after which |u| < eps for good, then bisect
    const slow = p.omega * (p.zeta - Math.sqrt(Math.max(0, p.zeta * p.zeta - 1)));
    const horizon = Math.max(0.05, 60 / slow);
    const step = Math.min(0.002, horizon / 2000);
    let last = 0;
    for (let t = 0; t <= horizon; t += step) {
        if (Math.abs(displacement(p, v0, t).u) >= e)
            last = t;
    }
    let lo = last;
    let hi = last + step;
    for (let i = 0; i < 40; ++i) {
        const mid = (lo + hi) / 2;
        if (Math.abs(displacement(p, v0, mid).u) >= e)
            lo = mid;
        else
            hi = mid;
    }
    return hi;
}

// Hermite cubic through (ta, ya) and (tb, yb) with slopes ma and mb (dy/dtau), at tau.
function hermite(ta, ya, ma, tb, yb, mb, tau) {
    const h = tb - ta;
    const s = (tau - ta) / h;
    const s2 = s * s;
    const s3 = s2 * s;
    return (2 * s3 - 3 * s2 + 1) * ya + (s3 - 2 * s2 + s) * h * ma
        + (-2 * s3 + 3 * s2) * yb + (s3 - s2) * h * mb;
}

// The fit of one spring over normalised time tau in [0, 1] (real time tau * T): the analytic
// progress and slope, the error of one Hermite segment and the greedy choice of knots.
function fitter(p, v0, T) {
    const yAt = tau => tau >= 1 ? 1 : 1 + displacement(p, v0, tau * T).u;
    const mAt = tau => displacement(p, v0, Math.min(1, tau) * T).v * T;
    const segError = (ta, tb) => {
        const ya = yAt(ta), ma = mAt(ta), yb = yAt(tb), mb = mAt(tb);
        let worst = 0;
        const n = 24;
        for (let i = 1; i < n; ++i) {
            const tau = ta + (tb - ta) * i / n;
            worst = Math.max(worst, Math.abs(hermite(ta, ya, ma, tb, yb, mb, tau) - yAt(tau)));
        }
        return worst;
    };
    // Knots of the longest segments within `limit`, at most `cap` segments: the last one then
    // runs to the end whatever its error, so the list always ends at 1.
    const knotsWithin = (limit, cap) => {
        const knots = [0];
        let ta = 0;
        fit.sampled = 0;
        while (ta < 1) {
            const rest = segError(ta, 1);
            if (knots.length >= cap || rest <= limit) {
                fit.sampled = Math.max(fit.sampled, rest);
                knots.push(1);
                break;
            }
            // longest acceptable segment from ta (binary search on its end)
            let good = Math.min(1, ta + 1e-3);
            let bad = 1;
            for (let i = 0; i < 18; ++i) {
                const mid = (good + bad) / 2;
                if (segError(ta, mid) <= limit)
                    good = mid;
                else
                    bad = mid;
            }
            fit.sampled = Math.max(fit.sampled, segError(ta, good));
            knots.push(good);
            ta = good;
        }
        return knots;
    };
    // sampled: the largest error of the last knotsWithin on its own sample points
    const fit = { yAt: yAt, mAt: mAt, knotsWithin: knotsWithin, sampled: 0 };
    return fit;
}

// Cubic Bezier segments through the knots i0..i1 (Hermite with the analytic slopes, so x is
// linear in the Bezier parameter), rescaled so the piece runs from (0, 0) to (1, 1): x from
// knots[i0] to knots[i1], y from y0 to y1. The last point is exactly (1, 1).
function piecePoints(f, knots, i0, i1, y0, y1) {
    const xa = knots[i0];
    const xs = knots[i1] - xa;
    const ys = y1 - y0;
    const points = [];
    for (let i = i0 + 1; i <= i1; ++i) {
        const a = knots[i - 1];
        const b = knots[i];
        const h = b - a;
        const ya = i - 1 === i0 ? y0 : f.yAt(a);
        const yb = i === i1 ? y1 : f.yAt(b);
        const ma = f.mAt(a), mb = f.mAt(b);
        points.push((a + h / 3 - xa) / xs, (ya + ma * h / 3 - y0) / ys,
                    (b - h / 3 - xa) / xs, (yb - mb * h / 3 - y0) / ys,
                    i === i1 ? 1 : (b - xa) / xs, i === i1 ? 1 : (yb - y0) / ys);
    }
    return points;
}

/**
 * Fits y over normalised time tau in [0, 1] (real time tau * T) with consecutive cubic Bezier
 * segments, each a Hermite cubic with the analytic end slopes, so x is linear in the Bezier
 * parameter and Qt evaluates it exactly. Segments are made as long as possible while the error
 * stays within tol. A curve that would need more than MAX_SEGMENTS segments (a high bounce, a
 * strong retarget) gets the smallest wider tolerance that fits in MAX_SEGMENTS; maxError tells
 * the error reached. The last point is exactly (1, 1), as Easing.BezierSpline requires.
 * One curve for one animation; fitChunks() keeps the tolerance with a chain of them.
 *
 * Returns {points, segments, maxError}; points is the flat list
 * [c1x, c1y, c2x, c2y, x, y, ...] for `easing.bezierCurve`. maxError is measured on a dense grid
 * as Qt plays the curve; with `measure` false it is only the error on the fit's own samples
 * (several times cheaper, for curves made while the island moves).
 */
export function fitBezier(p, v0, T, tol, measure) {
    const tolerance = (tol === undefined ? FIT_TOLERANCE : tol) * 0.9;
    const f = fitter(p, v0, T);
    const tooMany = limit => f.knotsWithin(limit, MAX_SEGMENTS + 1).length - 1 > MAX_SEGMENTS;

    let knots = f.knotsWithin(tolerance, MAX_SEGMENTS + 1);
    if (knots.length - 1 > MAX_SEGMENTS)
        knots = f.knotsWithin(smallestLimit(tolerance, tooMany), MAX_SEGMENTS);
    const points = piecePoints(f, knots, 0, knots.length - 1, 0, 1);
    return {
        points: points,
        segments: knots.length - 1,
        maxError: measure === false ? f.sampled : splineError(points, f.yAt)
    };
}

// The smallest limit above `start` for which tooMany(limit) is false (doubling, then bisection).
function smallestLimit(start, tooMany) {
    let lo = start;
    let hi = start * 2;
    while (hi < 4 && tooMany(hi)) {
        lo = hi;
        hi *= 2;
    }
    for (let i = 0; i < 10; ++i) {
        const mid = (lo + hi) / 2;
        if (tooMany(mid))
            lo = mid;
        else
            hi = mid;
    }
    return hi;
}

/**
 * Splits the knots into pieces of at most MAX_SEGMENTS segments (one Qt curve each). A piece
 * must change y (it is rescaled by its rise), so a piece end where y has not moved is pulled
 * back by a knot. Returns the knot indices of the piece ends, or null for more than `maxPieces`.
 */
function pieceEnds(knots, yAt, maxPieces) {
    const last = knots.length - 1;
    const ends = [];
    let i = 0;
    while (i < last) {
        let j = Math.min(last, i + MAX_SEGMENTS);
        const y0 = yAt(knots[i]);
        while (j > i + 1 && Math.abs((j === last ? 1 : yAt(knots[j])) - y0) < 1e-9)
            --j;
        ends.push(j);
        if (ends.length > maxPieces)
            return null;
        i = j;
    }
    return ends;
}

/**
 * The spring as a chain of Qt curves played one after another, within tol everywhere: a curve
 * that fits in MAX_SEGMENTS segments is one piece (the same points as fitBezier); a longer one
 * is cut into pieces of at most MAX_SEGMENTS segments, so the fit keeps its tolerance instead
 * of widening it. Only a chain longer than MAX_PIECES pieces (bounces the settings do not
 * allow, or extreme retarget velocities on very bouncy springs) widens the tolerance.
 *
 * Returns {pieces, segments, maxError}; each piece is
 *   {points, x0, x1, y0, y1}: Easing.BezierSpline points from (0, 0) to (1, 1) that play the
 *   spring from normalised time x0 to x1, while the progress goes from y0 to y1.
 * Pieces are contiguous: x0 of the first is 0, x1 of the last is 1 and its y1 is exactly 1.
 * maxError and `measure` as in fitBezier.
 */
export function fitChunks(p, v0, T, tol, measure) {
    const tolerance = (tol === undefined ? FIT_TOLERANCE : tol) * 0.9;
    const f = fitter(p, v0, T);
    const cap = MAX_SEGMENTS * MAX_PIECES;
    const plan = limit => {
        const knots = f.knotsWithin(limit, cap + 1);
        const ends = knots.length - 1 > cap ? null : pieceEnds(knots, f.yAt, MAX_PIECES);
        return ends ? { knots: knots, ends: ends } : null;
    };
    let chosen = plan(tolerance);
    if (!chosen)
        chosen = plan(smallestLimit(tolerance, limit => !plan(limit)));
    const knots = chosen.knots;
    const pieces = [];
    let i0 = 0;
    for (const i1 of chosen.ends) {
        const y0 = i0 === 0 ? 0 : f.yAt(knots[i0]);
        const y1 = i1 === knots.length - 1 ? 1 : f.yAt(knots[i1]);
        pieces.push({
            points: piecePoints(f, knots, i0, i1, y0, y1),
            x0: knots[i0],
            x1: i1 === knots.length - 1 ? 1 : knots[i1],
            y0: y0,
            y1: y1
        });
        i0 = i1;
    }
    return {
        pieces: pieces,
        segments: knots.length - 1,
        maxError: measure === false ? f.sampled : chainError(pieces, f.yAt)
    };
}

/** Progress of a chain of pieces at normalised time x, as the chained animations play it. */
export function evalChain(pieces, x) {
    return chainAt(pieces, x).y;
}

/**
 * Progress y and its slope dy/dx of a chain of pieces at normalised time x (0..1), evaluated
 * like Qt plays each piece (see splineAt).
 */
export function chainAt(pieces, x) {
    if (x >= 1 || pieces.length === 0)
        return { y: 1, slope: 0 };
    const xc = Math.max(0, x);
    for (let k = 0; k < pieces.length; ++k) {
        const c = pieces[k];
        if (xc < c.x1 || k === pieces.length - 1) {
            const xs = c.x1 - c.x0;
            const ys = c.y1 - c.y0;
            const s = splineAt(c.points, (xc - c.x0) / xs);
            return { y: c.y0 + ys * s.y, slope: ys * s.slope / xs };
        }
    }
    return { y: 1, slope: 0 };
}

/** Maximum deviation of a chain from yAt(tau) on a dense grid. */
export function chainError(pieces, yAt) {
    let worst = 0;
    const n = 600 * pieces.length;
    for (let i = 0; i <= n; ++i) {
        const x = i / n;
        worst = Math.max(worst, Math.abs(evalChain(pieces, x) - yAt(x)));
    }
    return worst;
}

/**
 * Value of an Easing.BezierSpline point list at x in [0, 1], evaluated like Qt does: find the
 * segment by x, solve x(s) = x for the Bezier parameter s, return y(s).
 */
export function evalSpline(points, x) {
    if (x <= 0)
        return 0;
    if (x >= 1)
        return 1;
    const i = locate(points, x);
    return i < 0 ? 1 : bez(hit.y0, points[i + 1], points[i + 3], points[i + 5], hit.s);
}

/**
 * Value y and slope dy/dx of an Easing.BezierSpline point list at x (clamped to [0, 1]): the
 * segment is found by x and x(s) = x solved for the Bezier parameter s, as Qt plays it.
 */
export function splineAt(points, x) {
    const i = locate(points, Math.max(0, Math.min(1, x)));
    if (i < 0)
        return { y: 1, slope: 0 };
    const dx = bezSlope(hit.x0, points[i], points[i + 2], points[i + 4], hit.s);
    return {
        y: bez(hit.y0, points[i + 1], points[i + 3], points[i + 5], hit.s),
        slope: dx > 0 ? bezSlope(hit.y0, points[i + 1], points[i + 3], points[i + 5], hit.s) / dx : 0
    };
}

// The segment of x (index of its first control point, -1 for none) with its start point and
// the Bezier parameter of x in hit (reused, so evaluating allocates nothing).
const hit = { x0: 0, y0: 0, s: 0 };
function locate(points, x) {
    let x0 = 0;
    let y0 = 0;
    for (let i = 0; i + 5 < points.length; i += 6) {
        const x3 = points[i + 4];
        if (x <= x3 || i + 6 >= points.length) {
            const x1 = points[i], x2 = points[i + 2];
            // bisection on the monotonic x(s)
            let lo = 0, hi = 1;
            for (let k = 0; k < 50; ++k) {
                const s = (lo + hi) / 2;
                if (bez(x0, x1, x2, x3, s) < x)
                    lo = s;
                else
                    hi = s;
            }
            hit.x0 = x0;
            hit.y0 = y0;
            hit.s = (lo + hi) / 2;
            return i;
        }
        x0 = x3;
        y0 = points[i + 5];
    }
    return -1;
}

function bez(a, b, c, d, s) {
    const r = 1 - s;
    return r * r * r * a + 3 * r * r * s * b + 3 * r * s * s * c + s * s * s * d;
}

function bezSlope(a, b, c, d, s) {
    const r = 1 - s;
    return 3 * (r * r * (b - a) + 2 * r * s * (c - b) + s * s * (d - c));
}

/** Maximum deviation of a spline from yAt(tau) on a dense grid. */
export function splineError(points, yAt) {
    let worst = 0;
    const n = 600;
    for (let i = 0; i <= n; ++i) {
        const x = i / n;
        worst = Math.max(worst, Math.abs(evalSpline(points, x) - yAt(x)));
    }
    return worst;
}
