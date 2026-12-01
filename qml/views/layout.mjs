// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sizes of the island's shapes from the style and measured content.
// Text can only be measured in QML, so the view passes measured widths in; everything else
// is computed here.
//
// Pure module: no Qt imports.

/** Smallest even integer >= v (resting widths are even, so the centre is exact). */
export function even(v) {
    const c = Math.ceil(v - 1e-6);
    return c % 2 === 0 ? c : c + 1;
}

/** v rounded up to a multiple of step, then to an even integer. */
export function quantise(v, step) {
    const s = Math.max(1, step || 1);
    return even(Math.ceil(v / s - 1e-6) * s);
}

/** Pixel rounding of a rendered coordinate. */
export function snap(v, dpr) {
    const d = dpr > 0 ? dpr : 1;
    return Math.round(v * d) / d;
}

/**
 * A centred width rounded to an even number of device pixels on every frame: both
 * edges then sit on whole pixels at the same distance from the centre and move together. A
 * width left fractional while x is rounded moves its right edge back by a pixel each time x
 * steps (a one-pixel shimmer on one side only while a spring settles).
 */
export function snapEven(v, dpr) {
    const d = dpr > 0 ? dpr : 1;
    return 2 * Math.round(v * d / 2) / d;
}

/** Concentric inner radius. */
export function concentric(outer, inset) {
    return Math.max(0, outer - inset);
}

/**
 * Concentric safe area of a card corner: the distance from the card's side at which an
 * element with corner radius `r`, spanning [top, bottom] in card coordinates, keeps at least
 * `margin` from the card's rounded outline (card height `h`, corner radius `R`). Never less than
 * `margin`; an element beside the straight part of the side needs no more.
 */
export function cornerInset(R, h, margin, r, top, bottom) {
    const rr = Math.max(0, Math.min(R, h / 2));
    const room = rr - margin - Math.max(0, r);       // radius left for the element's corner centre
    if (room <= 0)
        return Math.max(margin, rr - Math.max(0, r));
    // vertical distance of the element's corner centre from the outline's corner centre
    const dy = Math.max(rr - (top + r), (bottom - r) - (h - rr), 0);
    if (dy >= room)
        return Math.max(margin, rr - r);
    return Math.max(margin, rr - Math.sqrt(room * room - dy * dy) - r);
}

/** Extra inset on both axes that fits a corner element of radius `r` into the inner corner `Ri`. */
export function cornerDiagonal(Ri, r) {
    return Math.max(0, Ri - Math.max(0, r)) * (1 - Math.SQRT1_2);
}

/** Radius clamped to the shape. */
export function clampRadius(r, w, h) {
    return Math.max(0, Math.min(r, Math.min(w, h) / 2));
}

/** Horizontal position of a centred shape. */
export function centreX(surfaceWidth, w) {
    return Math.round((surfaceWidth - w) / 2);
}

/**
 * The centre of a shape of width w in a surface: the middle of the surface, or, when
 * the island sits on a panel widget's anchor (anchorX >= 0), the anchor moved just enough for
 * the shape to stay inside the surface. A shape wider than the surface starts at its left edge.
 * `dx` moves the shape off the island's centre (a three-part capsule that keeps its centre part
 * on it); it is clamped the same way. `reach` ({left, right}, optional, see
 * besideReach) is what is drawn beside the shape on each side, its shadow and its circles: near a
 * surface edge the shape moves towards the middle until they fit too.
 */
export function shapeCentre(surfaceWidth, w, anchorX, dx, reach) {
    const ws = Number(surfaceWidth) || 0;
    const a = Number(anchorX);
    const off = Number(dx) || 0;
    const anchored = Number.isFinite(a) && a >= 0;
    if (!anchored && off === 0)
        return ws / 2;
    const half = Math.max(0, Number(w) || 0) / 2;
    const lo = half + Math.max(0, (reach && Number(reach.left)) || 0);
    const hi = ws - half - Math.max(0, (reach && Number(reach.right)) || 0);
    const c = (anchored ? a : ws / 2) + off;
    // without room for everything the shortfall is shared by both sides (the shape itself
    // stays inside)
    const fitted = lo <= hi ? Math.max(lo, Math.min(hi, c)) : (lo + hi) / 2;
    return Math.max(half, Math.min(ws - half, fitted));
}

/**
 * What is drawn beside a main shape beyond its edges, on each side ({left, right}): the preset's
 * shadow, and on the side of a detached circle the gap and the circle with its shadow.
 * `circles` = [{w, side (+1 right, -1 left), travel (0 absorbed .. 1 out, default 1)}].
 */
export function besideReach(st, circles) {
    const s = shadowReach(st);
    let left = 0, right = 0;
    for (const c of circles || []) {
        const t = c.travel === undefined ? 1 : Math.max(0, Number(c.travel) || 0);
        const e = t * (st.minimal.gap + Math.max(0, Number(c.w) || 0));
        if (c.side > 0)
            right = Math.max(right, e);
        else
            left = Math.max(left, e);
    }
    return { left: s + left, right: s + right };
}

/**
 * Compact width: 2 paddingX + leading + gap + trailing, each part >= partMinWidth;
 * with a centre (clock or gap) both parts take the wider part's width; quantised up to
 * widthStep; at most compact.maxWidth. A trailing part of width 0 (slot "none") is left out
 * when there is no centre. Returns {width, part, center}.
 */
export function compactWidth(st, leadingW, trailingW, centerW) {
    const c = st.compact;
    const pad = st.shape.paddingX;
    const gap = st.shape.partGap;
    let lead = Math.max(leadingW, c.partMinWidth);
    let trail = trailingW > 0 ? Math.max(trailingW, c.partMinWidth) : 0;
    let w;
    let center = 0;
    if (c.center === "clock" || c.center === "gap") {
        const part = Math.max(lead, trail > 0 ? trail : c.partMinWidth);
        lead = part;
        trail = part;
        center = c.center === "clock" ? Math.max(0, centerW) : Math.max(0, c.centerGap - gap);
        w = 2 * pad + 2 * part + 2 * gap + center;
    } else {
        w = 2 * pad + lead + (trail > 0 ? gap + trail : 0);
    }
    const width = Math.min(quantise(w, c.widthStep), even(c.maxWidth));
    // the parts fill the final width: equal parts around a centre, or the leading part takes
    // what the trailing part leaves (it elides when the pill is at its maximum width)
    if (c.center === "clock" || c.center === "gap") {
        const part = Math.max(0, Math.floor((width - 2 * pad - 2 * gap - center) / 2));
        lead = part;
        trail = part;
    } else {
        trail = Math.min(trail, Math.max(0, Math.floor((width - 2 * pad - gap) / 2)));
        lead = Math.max(0, width - 2 * pad - (trail > 0 ? gap + trail : 0));
    }
    return { width: width, leading: lead, trailing: trail, center: center };
}

/**
 * Three-part idle width: left | centre | right with the side parts mirrored so
 * the centre part sits at the exact centre. Without mirrored widths the parts stand in one row;
 * with `threePart.align` "center" the shape is then moved off the island's centre so that the
 * centre part stays on it. Returns {width, side, offset}: `offset` is the shape's
 * centre relative to the island's centre (negative: to the left).
 */
export function threePartWidth(st, leftW, centerW, rightW) {
    const pad = st.shape.paddingX;
    const gap = st.shape.partGap;
    const mirror = st.threePart.mirrorWidths;
    const side = mirror ? Math.max(leftW, rightW) : 0;
    const l = mirror ? side : leftW;
    const r = mirror ? side : rightW;
    const w = 2 * pad + l + r + centerW + (l > 0 ? gap : 0) + (r > 0 ? gap : 0);
    const width = even(w);
    let offset = 0;
    if (!mirror && st.threePart.align === "center") {
        // the middle of the centre part, from the shape's left edge (parts in one row)
        const mid = pad + l + (l > 0 ? gap : 0) + centerW / 2;
        offset = Math.round(width / 2 - mid);
    }
    return { width: width, side: side, offset: offset };
}

/**
 * The left edges of the three parts inside a capsule of `width`: mirrored, the centre part
 * at the middle and the sides at the edges; otherwise one row from the left padding.
 */
export function threePartPositions(st, width, leftW, centerW, rightW) {
    const pad = st.shape.paddingX;
    const gap = st.shape.partGap;
    if (st.threePart.mirrorWidths)
        return { left: pad, center: Math.round((width - centerW) / 2), right: width - pad - rightW };
    const center = pad + leftW + (leftW > 0 ? gap : 0);
    return { left: pad, center: center, right: center + centerW + (rightW > 0 ? gap : 0) };
}

/** Width of the idle clock pill. */
export function clockWidth(st, timeW) {
    return even(Math.max(2 * st.shape.paddingX + timeW, st.shape.height * 1.6));
}

/** Width of a detached circle: a circle, oval up to minimal.maxWidth for wider content. */
export function circleWidth(st, contentW) {
    // circles sit beside the pill, not at the centre, so they need no even width
    const inset = st.shape.contentInset;
    return Math.ceil(Math.max(st.minimal.size, Math.min(st.minimal.maxWidth, contentW + 2 * inset)) - 1e-6);
}

/** Card width: min(expanded.width, screenWidth - 2 screenMargin). */
export function cardWidth(st, screenWidth) {
    const avail = screenWidth > 0 ? screenWidth - 2 * st.expanded.screenMargin : st.expanded.width;
    return even(Math.min(st.expanded.width, avail));
}

/** Card height: content-driven, clamped to [minHeight, maxHeight]. */
export function cardHeight(st, contentH) {
    return Math.round(Math.max(st.expanded.minHeight, Math.min(st.expanded.maxHeight, contentH + 2 * st.expanded.paddingY)));
}

/**
 * Rest geometry of the main shape and the circles for a view, in surface coordinates.
 * `main` = {w, h, r, dx} (dx optional, see shapeCentre); `circles` = [{w, side (+1 right,
 * -1 left)}]. Returns a list of {x, y, width, height, radius} rectangles (only shapes with a
 * visible size).
 */
export function restRects(st, surfaceWidth, main, circles, anchorX, cueRoom) {
    const out = [];
    const top = st.shape.topMargin;
    // `cueRoom`: what the hover cue may add on each side of the main shape (kept free)
    const reach = besideReach(st, circles);
    const room = Math.max(0, Number(cueRoom) || 0);
    const centre = main ? shapeCentre(surfaceWidth, main.w, anchorX === undefined ? -1 : anchorX, main.dx || 0,
                                      { left: reach.left + room, right: reach.right + room })
                        : surfaceWidth / 2;
    if (main && main.w >= 1 && main.h >= 1) {
        out.push({ x: Math.round(centre - main.w / 2), y: top, width: main.w, height: main.h,
                   radius: clampRadius(main.r, main.w, main.h) });
    }
    if (main && circles) {
        for (const c of circles) {
            const h = st.minimal.size;
            const cx = centre + c.side * (main.w / 2 + st.minimal.gap + c.w / 2);
            out.push({ x: Math.round(cx - c.w / 2), y: top + Math.round((st.shape.height - h) / 2),
                       width: c.w, height: h, radius: h / 2 });
        }
    }
    return out;
}

function rectOk(r) {
    return r && r.width >= 1 && r.height >= 1;
}

/** Union of two rectangle sets (the input mask during a transition). */
export function unionRects(a, b) {
    return (a || []).filter(rectOk).concat((b || []).filter(rectOk));
}

/**
 * Intersection of two shape sets matched by index (the blur region during a transition).
 * Shapes present in only one set are left out.
 */
export function intersectRects(a, b) {
    const out = [];
    const n = Math.min((a || []).length, (b || []).length);
    for (let i = 0; i < n; ++i) {
        const p = a[i], q = b[i];
        const x = Math.max(p.x, q.x);
        const y = Math.max(p.y, q.y);
        const r = Math.min(p.x + p.width, q.x + q.width);
        const bt = Math.min(p.y + p.height, q.y + q.height);
        if (r - x >= 1 && bt - y >= 1) {
            const w = r - x, h = bt - y;
            out.push({ x: x, y: y, width: w, height: h, radius: clampRadius(Math.min(p.radius, q.radius), w, h) });
        }
    }
    return out;
}

/** Rectangles rounded outwards to whole pixels with `slack`. */
export function maskRects(rects, slack) {
    const s = slack === undefined ? 1 : slack;
    return (rects || []).filter(rectOk).map(r => {
        const x = Math.floor(r.x - s);
        const y = Math.floor(r.y - s);
        return {
            x: x, y: y,
            width: Math.ceil(r.x + r.width + s) - x,
            height: Math.ceil(r.y + r.height + s) - y,
            radius: Math.max(0, Math.round(r.radius))
        };
    });
}

/** Equality of rectangle lists (to avoid re-emitting the same mask). */
export function sameRects(a, b) {
    if ((a || []).length !== (b || []).length)
        return false;
    for (let i = 0; i < a.length; ++i) {
        const p = a[i], q = b[i];
        if (p.x !== q.x || p.y !== q.y || p.width !== q.width || p.height !== q.height || p.radius !== q.radius)
            return false;
    }
    return true;
}

/** How far the preset's shadow reaches outside a shape (0 without a shadow). */
export function shadowReach(st) {
    const s = st.shadow || {};
    return s.color && s.color !== "" && s.blur > 0 ? s.blur + Math.abs(s.offsetY || 0) : 0;
}

/**
 * The widest main shape that fits in a surface of width `surfaceWidth` together with its
 * shadow and `circles` (0..2) detached circles beside it (circle 0 on the right, circle 1 on
 * the left, each at most minimal.maxWidth after minimal.gap). Centred on the middle, the tighter
 * side decides. On an anchor (anchorX >= 0) the island moves towards the middle when it needs
 * the room (shapeCentre), so the whole surface counts: a pill is never narrowed because its
 * widget is near a screen edge. Infinity while the surface has no width yet.
 */
export function mainRoom(st, surfaceWidth, anchorX, circles) {
    const ws = Number(surfaceWidth) || 0;
    if (ws <= 0)
        return Infinity;
    const shadow = shadowReach(st);
    const beside = st.minimal.gap + st.minimal.maxWidth;
    if (anchorX >= 0)
        return Math.max(0, 2 * Math.floor((ws - 2 * shadow - (circles >= 1 ? beside : 0) - (circles >= 2 ? beside : 0)) / 2));
    const c = ws / 2;
    const right = ws - c - shadow - (circles >= 1 ? beside : 0);
    const left = c - shadow - (circles >= 2 ? beside : 0);
    return Math.max(0, 2 * Math.floor(Math.min(left, right)));
}

/** The narrowest compact pill worth showing beside circles: below it the circles stay in. */
export function minPillWidth(st) {
    return Math.max(2 * st.shape.height, 2 * st.compact.partMinWidth + 2 * st.shape.paddingX);
}

/** `st` with the compact pill limited to `maxWidth` (the text elides inside), or `st` itself. */
export function withCompactMax(st, maxWidth) {
    if (!(maxWidth < st.compact.maxWidth))
        return st;
    return Object.assign({}, st, { compact: Object.assign({}, st.compact, { maxWidth: Math.max(0, maxWidth) }) });
}

/**
 * Where clicks go through the island to the panel widget beneath it: the whole main
 * shape at rest, and the clock in the middle of a compact pill (with half the part gap on each
 * side), so that a click on the date or the time reaches the widget. `view` is the view being
 * shown, `main` the main shape's rest rectangle {x, y, width, height}, `clockWidth` the width
 * of a compact pill's clock (0: none). Returns a list of rectangles in surface coordinates.
 */
export function passRects(st, view, main, clockWidth) {
    if (!main || !(main.width >= 1) || !(main.height >= 1))
        return [];
    if (view === "idle")
        return [{ x: main.x, y: main.y, width: main.width, height: main.height, radius: main.radius || 0 }];
    if ((view === "compact" || view === "minimal") && st.compact.center === "clock" && clockWidth > 0) {
        const half = Math.ceil(clockWidth / 2 + st.shape.partGap / 2);
        const c = Math.round(main.x + main.width / 2);
        return [{ x: c - half, y: main.y, width: 2 * half, height: main.height, radius: 0 }];
    }
    return [];
}
