// SPDX-License-Identifier: GPL-3.0-or-later
//
// Spring profiles, animation roles and ready-to-play curves.
//
// A "curve" is everything a NumberAnimation needs: the Easing.BezierSpline point list and the
// duration in milliseconds, already multiplied by the animation factor. Factor 0 (Plasma
// animations off) or motion turned off makes every curve instant (duration 0). Curves are
// cached by (duration, bounce, quantised initial velocity); the factor only scales time.
//
// The animation style (setting appearance.animationStyle) is a layer on top
// of the profiles: it decides which effects run at all (bounce, the dissolve's scale and blur,
// the staggered dissolve, the viscous neck, motion stretch, hover cues, the shared element) and,
// for `simple`, replaces every profile by one plain curve. The profiles themselves stay as they are.
//
// Pure module: no Qt imports, time is always passed in.

import * as Spring from "./spring.mjs";

/** Profiles of token `motion.springs`: {duration s, bounce}. */
export const DEFAULT_SPRINGS = Object.freeze({
    smooth: Object.freeze({ duration: 0.5, bounce: 0 }),
    bouncy: Object.freeze({ duration: 0.5, bounce: 0.3 }),
    snappy: Object.freeze({ duration: 0.3, bounce: 0.1 })
});

/** Which profile animates what (tokens `motion.<role>`). */
export const DEFAULT_ROLES = Object.freeze({
    grow: "bouncy",
    shrink: "smooth",
    content: "smooth",
    hudInOut: "smooth",
    hudValue: "snappy",
    hover: "snappy",
    split: "bouncy"
});

/** Animation styles, from no motion to every effect. */
export const STYLES = Object.freeze(["off", "simple", "smooth", "expressive"]);
/** The style when the setting is missing: every effect, (bounce, dissolve, stretch, cues, shared element). */
export const DEFAULT_STYLE = "expressive";
/** The one curve of the `simple` style: no bounce, brisk (settles in about 0.5 s). */
export const SIMPLE_SPRING = Object.freeze({ duration: 0.35, bounce: 0 });

const STYLE_FEATURES = Object.freeze({
    off: Object.freeze({ bounce: false, dissolveScale: false, dissolveBlur: false, staggered: false,
                         goo: false, stretch: false, cues: false, shared: false }),
    simple: Object.freeze({ bounce: false, dissolveScale: false, dissolveBlur: false, staggered: false,
                            goo: false, stretch: false, cues: false, shared: true }),
    smooth: Object.freeze({ bounce: false, dissolveScale: false, dissolveBlur: false, staggered: true,
                            goo: false, stretch: false, cues: true, shared: true }),
    expressive: Object.freeze({ bounce: true, dissolveScale: true, dissolveBlur: true, staggered: true,
                                goo: true, stretch: true, cues: true, shared: true })
});

/** A known style name, or the default. */
export function styleName(style) {
    return STYLES.indexOf(style) >= 0 ? style : DEFAULT_STYLE;
}

/**
 * What a style allows: {bounce, dissolveScale, dissolveBlur, staggered, goo,
 * stretch, cues, shared}. `staggered` is the dissolve (outgoing content faster, incoming
 * delayed); without it content cross-fades. `shared` is the moving icon.
 */
export function styleFeatures(style) {
    return STYLE_FEATURES[styleName(style)];
}

/**
 * Initial velocities are quantised for the cache: to V0_STEP spans per second up to 4 spans/s,
 * above that to binary steps of 1/512 to 1/256 of the value, so the speed a retarget hands over
 * changes by less than 0.2 % (no jump of the speed). Curves from rest (v0 = 0) are the ones
 * the cache is for; a retarget usually fits a curve of its own.
 */
export const V0_STEP = 1 / 64;
/** larger velocities are clamped to this magnitude. */
export const V0_MAX = 400;
/** The cache is dropped when it grows beyond this many curves (retargets add entries). */
export const CACHE_LIMIT = 256;

const cache = new Map();

function finite(v, fallback) {
    const n = Number(v);
    return Number.isFinite(n) ? n : fallback;
}

/**
 * Normalised motion options from tokens and settings:
 * {springs, roles, factor, overshoot, style, features}. `factor` is Plasma's
 * AnimationDurationFactor; `enabled` false, `reduce` true or the style `off` act as factor 0
 *. `style` is the animation style; the default keeps every effect.
 */
export function options(input) {
    const o = input || {};
    const springs = Object.assign({}, DEFAULT_SPRINGS);
    if (o.springs && typeof o.springs === "object") {
        for (const name of Object.keys(o.springs)) {
            const s = o.springs[name];
            if (s && typeof s === "object")
                springs[name] = {
                    duration: Math.max(0.05, Math.min(5, finite(s.duration, 0.5))),
                    bounce: Math.max(0, Math.min(0.9, finite(s.bounce, 0)))
                };
        }
    }
    const roles = Object.assign({}, DEFAULT_ROLES);
    if (o.roles && typeof o.roles === "object") {
        for (const role of Object.keys(o.roles)) {
            if (typeof o.roles[role] === "string" && springs[o.roles[role]])
                roles[role] = o.roles[role];
        }
    }
    const style = styleName(o.style);
    const features = styleFeatures(style);
    if (style === "simple") {
        // one plain curve for everything; the named profiles stay available
        springs.simple = SIMPLE_SPRING;
        for (const role of Object.keys(roles))
            roles[role] = "simple";
    }
    let factor = Math.max(0, finite(o.factor, 1));
    if (o.enabled === false || o.reduce === true || style === "off")
        factor = 0;
    return {
        springs: springs,
        roles: roles,
        factor: factor,
        overshoot: o.overshoot !== false && features.bounce,
        style: style,
        features: features
    };
}

/**
 * Profile {duration, bounce} by profile name or role name. With overshoot off the bounce is
 * removed, which turns `bouncy` into `smooth`.
 */
export function profile(nameOrRole, opts) {
    const o = opts || options();
    const name = o.roles[nameOrRole] || nameOrRole;
    const p = o.springs[name] || o.springs.smooth;
    return {
        name: name,
        duration: p.duration,
        bounce: o.overshoot ? p.bounce : 0
    };
}

/** Quantised initial velocity used for caching (spans per second of unscaled time). */
export function quantiseV0(v0) {
    const v = Math.max(-V0_MAX, Math.min(V0_MAX, finite(v0, 0)));
    const a = Math.abs(v);
    const step = a <= 4 ? V0_STEP : Math.pow(2, Math.floor(Math.log2(a)) - 8);
    const q = Math.round(v / step) * step;
    return q === 0 ? 0 : q;   // no negative zero in cache keys
}

/**
 * A playable curve for a profile.
 *   prof    {duration, bounce} (see profile())
 *   v0      initial velocity in spans per real second (0 = from rest)
 *   opts    options()
 * Returns {points, pieces, pieceMs, duration (ms), settle (s, unscaled), params,
 *          v0 (unscaled, quantised), factor, instant, segments, maxError}.
 *   pieces   the spring within FIT_TOLERANCE as a chain of Qt curves (Spring.fitChunks), to be
 *            played one after another for pieceMs[k] milliseconds each (they add up to duration);
 *            one piece for the usual springs.
 *   points   one Qt curve for the whole move (the only piece, or for a longer chain a fit
 *            within MAX_SEGMENTS that may exceed the tolerance) for animations that cannot chain.
 *   segments, maxError  of the chain (maxError on the fit's own samples).
 */
export function curve(prof, v0, opts) {
    const o = opts || options();
    const f = o.factor;
    if (f <= 0) {
        const line = Object.freeze([1 / 3, 1 / 3, 2 / 3, 2 / 3, 1, 1]);
        return {
            points: line,
            pieces: Object.freeze([Object.freeze({ points: line, x0: 0, x1: 1, y0: 0, y1: 1 })]),
            pieceMs: [0],
            duration: 0,
            settle: 0,
            params: Spring.springParams(prof.duration, prof.bounce),
            v0: 0,
            factor: 0,
            instant: true,
            segments: 1,
            maxError: 0
        };
    }
    // velocity in the unscaled spring's time: y_f(t) = y(t / f)  =>  v_unscaled = v_real * f
    const vq = quantiseV0(finite(v0, 0) * f);
    const key = prof.duration + "|" + prof.bounce + "|" + vq;
    let base = cache.get(key);
    if (!base) {
        const params = Spring.springParams(prof.duration, prof.bounce);
        const settle = Spring.settleTime(params, vq);
        const chain = Spring.fitChunks(params, vq, settle, undefined, false);
        // the one-curve fit of a chain is made only if something asks for it
        let single = chain.pieces.length === 1 ? Object.freeze(chain.pieces[0].points) : null;
        if (cache.size >= CACHE_LIMIT)
            cache.clear();
        base = Object.freeze({
            get points() {
                if (!single)
                    single = Object.freeze(Spring.fitBezier(params, vq, settle, undefined, false).points);
                return single;
            },
            pieces: Object.freeze(chain.pieces.map(c => Object.freeze({
                points: Object.freeze(c.points), x0: c.x0, x1: c.x1, y0: c.y0, y1: c.y1
            }))),
            settle: settle,
            params: params,
            v0: vq,
            segments: chain.segments,
            maxError: chain.maxError
        });
        cache.set(key, base);
    }
    const duration = Math.max(1, Math.round(base.settle * f * 1000));
    // whole milliseconds per piece that add up to the duration exactly
    const pieceMs = [];
    let start = 0;
    for (let k = 0; k < base.pieces.length; ++k) {
        const end = k === base.pieces.length - 1 ? duration : Math.round(duration * base.pieces[k].x1);
        pieceMs.push(Math.max(0, end - start));
        start = Math.max(start, end);
    }
    return {
        get points() {
            return base.points;
        },
        pieces: base.pieces,
        pieceMs: pieceMs,
        duration: duration,
        settle: base.settle,
        params: base.params,
        v0: base.v0,
        factor: f,
        instant: false,
        segments: base.segments,
        maxError: base.maxError
    };
}

/** Curve for an animation role (grow, shrink, content, ...). */
export function roleCurve(role, v0, opts) {
    const o = opts || options();
    return curve(profile(role, o), v0, o);
}

/** Number of cached base curves (for tests). */
export function cacheSize() {
    return cache.size;
}

export function clearCache() {
    cache.clear();
}

/** Normalised progress of a running curve after elapsedMs of real time. */
export function progressAt(c, elapsedMs) {
    if (c.instant || c.duration <= 0)
        return 1;
    const t = Math.max(0, elapsedMs) / 1000 / c.factor;
    if (t >= c.settle)
        return 1;
    return Spring.progressAt(c.params, c.v0, t);
}

/** Normalised velocity (spans per real second) of a running curve after elapsedMs. */
export function velocityAt(c, elapsedMs) {
    if (c.instant || c.duration <= 0)
        return 0;
    const t = Math.max(0, elapsedMs) / 1000 / c.factor;
    if (t >= c.settle)
        return 0;
    return Spring.displacement(c.params, c.v0, t).v / c.factor;
}

/**
 * Progress and velocity of a curve as its animations play it (the chain of pieces, each for its
 * whole milliseconds), after elapsedMs of animation time: {progress, velocity}, velocity in
 * spans per real second. This is what is on screen, so a retarget continues from it.
 */
export function playedAt(c, elapsedMs) {
    if (c.instant || c.duration <= 0)
        return { progress: 1, velocity: 0 };
    const t = Math.max(0, finite(elapsedMs, 0));
    if (t >= c.duration)
        return { progress: 1, velocity: 0 };
    let start = 0;
    for (let k = 0; k < c.pieces.length; ++k) {
        const ms = c.pieceMs[k];
        if (t < start + ms || k === c.pieces.length - 1) {
            const piece = c.pieces[k];
            const rise = piece.y1 - piece.y0;
            if (ms <= 0)
                return { progress: piece.y1, velocity: 0 };
            const s = Spring.splineAt(piece.points, (t - start) / ms);
            return {
                progress: piece.y0 + rise * s.y,
                velocity: rise * s.slope / ms * 1000
            };
        }
        start += ms;
    }
    return { progress: 1, velocity: 0 };
}

/**
 * Retargeting. A value animated from `from` to `to` with curve `c` for `elapsedMs` of
 * animation time (the time the running animation has played, not the wall clock) is sent to
 * `newTarget`. Returns {action, from, v0}:
 *   "none"   the same target, keep running;
 *   "jump"   the remaining span is below one device pixel: set the value directly;
 *   "spring" start a new curve from the current value with initial velocity v0 (spans/s of
 *            the new span): the velocity of the curve as played at that time (playedAt).
 * `current` is the value shown now (the animated property), `pixel` the size of one device pixel.
 */
export function retarget(state, newTarget, pixel) {
    const px = pixel > 0 ? pixel : 1;
    const current = state.current;
    if (state.running && Math.abs(newTarget - state.to) < 1e-6)
        return { action: "none", from: current, v0: 0 };
    const span = newTarget - current;
    if (Math.abs(span) < px)
        return { action: "jump", from: newTarget, v0: 0 };
    let v0 = 0;
    if (state.running && state.curve) {
        const velocity = playedAt(state.curve, state.elapsedMs).velocity * (state.to - state.from);
        v0 = velocity / span;
    }
    return { action: "spring", from: current, v0: Math.max(-V0_MAX, Math.min(V0_MAX, v0)) };
}

/**
 * First time (ms, real) at which the curve's progress reaches `fraction` (0..1), searched on
 * the analytic solution. Used to schedule the viscous neck around the contact point.
 */
export function timeToReach(c, fraction) {
    if (c.instant || c.duration <= 0)
        return 0;
    const steps = 400;
    for (let i = 0; i <= steps; ++i) {
        const t = c.settle * i / steps;
        if (Spring.progressAt(c.params, c.v0, t) >= fraction) {
            // refine between the previous sample and this one
            let lo = c.settle * Math.max(0, i - 1) / steps;
            let hi = t;
            for (let k = 0; k < 30; ++k) {
                const mid = (lo + hi) / 2;
                if (Spring.progressAt(c.params, c.v0, mid) >= fraction)
                    hi = mid;
                else
                    lo = mid;
            }
            return hi * c.factor * 1000;
        }
    }
    return c.duration;
}

/**
 * Velocity profile of a curve, for motion stretching: the time of the speed peak, the time at
 * which the speed first falls back to zero (end of the first swing) and the peak speed in spans
 * per real second. Times in real ms.
 */
export function velocityProfile(c) {
    if (c.instant || c.duration <= 0)
        return { peakMs: 0, stopMs: 0, peak: 0 };
    const steps = 400;
    const vAt = t => Spring.displacement(c.params, c.v0, t).v;
    let peak = 0;
    let peakT = 0;
    let i = 0;
    for (; i <= steps; ++i) {
        const t = c.settle * i / steps;
        const v = vAt(t);
        if (Math.abs(v) >= Math.abs(peak)) {
            peak = v;
            peakT = t;
        } else {
            break;
        }
    }
    let stopT = c.settle;
    for (; i <= steps; ++i) {
        const t = c.settle * i / steps;
        const v = vAt(t);
        if (Math.sign(v) !== Math.sign(peak) || Math.abs(v) < 1e-3 * Math.abs(peak)) {
            stopT = t;
            break;
        }
    }
    return {
        peakMs: peakT * c.factor * 1000,
        stopMs: stopT * c.factor * 1000,
        peak: Math.abs(peak) / c.factor
    };
}

/**
 * Content dissolve timings for the current options and tokens:
 * {outMs, inMs, delayMs, outCurve, inCurve, scale, blur}. The outgoing content uses the content
 * profile time-scaled by `contentOutTimeScale`; the incoming one starts after `contentDelay`.
 * `scale` (the scale content leaves to and comes from) and `blur` (px) follow the style: only
 * `expressive` scales and blurs; without the staggered dissolve (`simple`, `off`) both contents
 * cross-fade at the same time.
 */
export function dissolve(tokens, opts) {
    const o = opts || options();
    const t = tokens || {};
    const f = o.features || styleFeatures(DEFAULT_STYLE);
    const timeScale = f.staggered ? Math.max(0.1, Math.min(1, finite(t.contentOutTimeScale, 0.5))) : 1;
    const delay = f.staggered ? Math.max(0, finite(t.contentDelay, 0.08)) : 0;
    const inCurve = roleCurve("content", 0, o);
    const outCurve = Object.assign({}, inCurve, {
        duration: o.factor > 0 ? Math.max(1, Math.round(inCurve.duration * timeScale)) : 0
    });
    return {
        outMs: outCurve.duration,
        inMs: inCurve.duration,
        delayMs: Math.round(delay * o.factor * 1000),
        outCurve: outCurve,
        inCurve: inCurve,
        scale: f.dissolveScale ? Math.max(0.5, Math.min(1, finite(t.contentScale, 0.92))) : 1,
        blur: f.dissolveBlur ? Math.max(0, Math.min(64, finite(t.contentBlur, 12))) : 0
    };
}

/**
 * The role that animates a dimension in a view change:
 * HUD in and out -> hudInOut; split and merge -> split for the circle; otherwise grow or
 * shrink by the direction of the change.
 */
export function roleFor(fromView, toView, grows) {
    if (fromView === "hud" || toView === "hud")
        return "hudInOut";
    return grows ? "grow" : "shrink";
}
