// SPDX-License-Identifier: GPL-3.0-or-later
//
// Target sizes of the island's shapes from the design tokens (sizes only). Pure module
// Text widths come from an injected `measure(text, role)` function; the QML wrapper
// passes one based on FontMetrics, tests pass a deterministic one.
//   roles: "title", "subtitle", "body", "slot" (slot text and countdowns), "time", "date"
// All widths are even integers at rest so that the pill is centred to the logical pixel.

import * as P from "./presenter.mjs";

export const CARD_LEADING = 44;          // leading image or icon of the standard card
export const CARD_BUTTON_HEIGHT = 32;    // action buttons at least 32 px high
export const MEDIA_BUTTON_HEIGHT = 40;
export const CARD_ROW_HEIGHT = 28;       // banner, in-place HUD, "+N more", list rows
export const MENU_ITEM_HEIGHT = 30;
export const MENU_PADDING = 6;
// The longest context menu: Dismiss "‹title›", Dismiss all, Swap, Hide for 1 hour, Settings.
export const MENU_MAX_ITEMS = 5;

export function even(n) {
    const r = Math.round(n);
    return r % 2 === 0 ? r : r + 1;
}

// Quantised up to `step` (compact.widthStep), capped at `max`, even.
export function quantise(w, step, max) {
    let q = step > 0 ? Math.ceil(w / step) * step : Math.ceil(w);
    if (max > 0 && q > max) q = max;
    if (q % 2 !== 0) q -= 1;
    return Math.max(0, q);
}

export function lineHeight(size) {
    return Math.round(size * 1.35);
}

function fontFor(tokens, role) {
    const f = tokens.font || {};
    const tp = tokens.threePart || {};
    switch (role) {
    case "title": return { size: f.titleSize || 13, weight: f.titleWeight || 600 };
    case "subtitle": return { size: f.subtitleSize || 12, weight: 400 };
    case "body": return { size: f.bodySize || 13, weight: 400 };
    case "time": return { size: tp.timeSize || 16, weight: tp.timeWeight || 600 };
    case "date": return { size: tp.dateSize || 13, weight: 400 };
    }
    return { size: f.titleSize || 13, weight: f.titleWeight || 600 };
}

// Deterministic approximation used when no font measurement is available (and in tests).
export function approxMeasure(tokens) {
    return function (text, role) {
        const f = fontFor(tokens, role);
        let n = 0;
        for (const ch of String(text)) n++;
        return Math.ceil(n * f.size * (f.weight >= 600 ? 0.6 : 0.55));
    };
}

export function fontSpec(tokens, role) {
    const f = fontFor(tokens, role);
    return { family: (tokens.font && tokens.font.family) || "", pixelSize: f.size, weight: f.weight };
}

// Width templates with tabular digits, so that a running countdown does not change the width
// every second (only when it crosses one hour).
function countdownTemplate(ms) {
    const h = Math.floor(Math.max(0, ms) / 3600000);
    if (h <= 0) return "00:00";
    return (h >= 10 ? "00" : "0") + ":00:00";
}

function square(tokens) {
    return Math.max(0, tokens.shape.height - 2 * tokens.shape.contentInset);
}

// Width of a compact slot.
export function slotWidth(slot, tokens, measure, now) {
    if (!slot) return 0;
    const sq = square(tokens);
    switch (slot.type) {
    case "icon":
    case "image":
    case "ring":
    case "glyph":
    case "spinner":
        return sq;
    case "progress":
        return 2 * sq;
    case "text":
        return slot.value ? measure(slot.value, "slot") : 0;
    case "countdown":
        return measure(countdownTemplate(slot.value - now), "slot");
    case "countup":
        return measure(countdownTemplate(now - slot.value), "slot");
    }
    return 0;
}

function shapeRadius(tokens, h) {
    return Math.min(tokens.shape.radius, h / 2);
}

// Compact pill of one content. centerMode: "none", "gap" or "clock".
export function compactTarget(c, tokens, measure, env, now, centerMode, extraTrailing) {
    const sh = tokens.shape;
    const cp = tokens.compact;
    const mode = centerMode || cp.center;
    const H = sh.height;
    const pad = sh.paddingX;
    const gap = sh.partGap;
    const minPart = cp.partMinWidth;
    const max = cp.maxWidth;
    const lead = slotWidth(c.leading, tokens, measure, now);
    let title = cp.showTitle && c.title ? measure(c.title, "title") : 0;
    let sub = cp.showSubtitle && c.subtitle && c.compactSubtitle ? measure(" · " + c.subtitle, "subtitle") : 0;
    const trail = slotWidth(c.trailing, tokens, measure, now) + (extraTrailing || 0);
    let C = 0;
    if (mode === "gap") C = cp.centerGap;
    else if (mode === "clock") C = measure((env && env.clock && env.clock.timeText) || "00:00", "time");
    const total = function (L, T) {
        if (mode === "none") return 2 * pad + L + gap + T;
        return 2 * pad + 2 * Math.max(L, T) + 2 * gap + C;
    };
    const leadPart = function () { return Math.max(minPart, lead + (title > 0 ? gap + title : 0) + sub); };
    const T = Math.max(minPart, trail);
    let L = leadPart();
    if (total(L, T) > max && sub > 0) {              // the subtitle shows only when it fits
        sub = 0;
        L = leadPart();
    }
    if (total(L, T) > max) {                          // the title is elided to fit
        const room = mode === "none" ? max - 2 * pad - gap - T : (max - 2 * pad - 2 * gap - C) / 2;
        L = Math.max(minPart, Math.floor(room));
        title = Math.max(0, L - lead - gap);
    }
    const width = quantise(total(L, T), cp.widthStep, max);
    const side = mode === "none" ? 0 : Math.max(L, T);
    return {
        width: width,
        height: H,
        radius: shapeRadius(tokens, H),
        parts: {
            leading: mode === "none" ? L : side,
            center: mode === "none" ? 0 : C,
            trailing: mode === "none" ? width - 2 * pad - gap - L : side,
            titleWidth: title,
            showSubtitle: sub > 0
        }
    };
}

// The transient in the main pill (HUD width): a value bar uses hud.width, other
// transients their compact composition without a centre.
export function hudTarget(c, tokens, measure, env, now) {
    if (c.kind === "hud" && c.progress >= 0) {
        const H = tokens.shape.height;
        return { width: even(tokens.hud.width), height: H, radius: shapeRadius(tokens, H),
                 parts: { leading: 0, center: 0, trailing: 0, titleWidth: 0, showSubtitle: false } };
    }
    return compactTarget(c, tokens, measure, env, now, "none");
}

// A detached circle: a square of minimal.size, an oval up to minimal.maxWidth for text.
export function circleTarget(c, tokens, measure, now) {
    const mi = tokens.minimal;
    const s = c.minimal;
    let w = mi.size;
    if (s && (s.type === "text" || s.type === "countdown" || s.type === "countup")) {
        let text = s.value || "";
        if (s.type === "countdown") text = P.formatShort(s.value - now).replace(/[0-9]/g, "0");
        if (s.type === "countup") text = P.formatElapsed(now - s.value).replace(/[0-9]/g, "0");
        const inner = measure(text, "slot") + 2 * tokens.shape.contentInset;
        w = Math.min(mi.maxWidth, Math.max(mi.size, inner));
    }
    // Circles are positioned from the pill's edge, not centred on the screen: no parity rule,
    // so that a 37 px circle stays round.
    return { width: Math.round(w), height: mi.size, radius: mi.size / 2 };
}

// Idle shape.
export function idleTarget(tokens, measure, env) {
    const sh = tokens.shape;
    const H = sh.height;
    const mode = tokens.idle.mode;
    const clock = (env && env.clock) || {};
    const none = { leading: 0, center: 0, trailing: 0, titleWidth: 0, showSubtitle: false };
    if (mode === "pill")
        return { width: even(tokens.idle.pillWidth), height: H, radius: shapeRadius(tokens, H), parts: none, visible: true };
    if (mode === "clock") {
        const w = quantise(2 * sh.paddingX + measure(clock.timeText || "00:00", "time"), tokens.compact.widthStep, 0);
        return { width: w, height: H, radius: shapeRadius(tokens, H), parts: none, visible: true };
    }
    if (mode === "threePart") {
        const tp = tokens.threePart;
        const part = function (what) {
            if (what === "date") return measure(clock.dateText || "", "date");
            if (what === "time") return measure(clock.timeText || "00:00", "time");
            if (what === "status") return (env && env.statusWidth) || 0;
            return 0;
        };
        let L = part(tp.left);
        const C = part(tp.center);
        let R = part(tp.right);
        if (tp.mirrorWidths) {
            L = Math.max(L, R);
            R = L;
        }
        const w = quantise(2 * sh.paddingX + L + C + R + 2 * sh.partGap, tokens.compact.widthStep, 0);
        return { width: w, height: H, radius: shapeRadius(tokens, H),
                 parts: { leading: L, center: C, trailing: R, titleWidth: 0, showSubtitle: false }, visible: true };
    }
    return { width: 0, height: H, radius: shapeRadius(tokens, H), parts: none, visible: false };
}

function wrapLines(text, width, measure) {
    if (!text || width <= 0) return 0;
    const paragraphs = text.split("\n");
    let n = 0;
    for (let i = 0; i < paragraphs.length; i++) {
        const w = paragraphs[i] ? measure(paragraphs[i], "body") : 0;
        n += Math.max(1, Math.ceil(w / width));
    }
    return n;
}

// Width of the expanded card: min(expanded.width, screenWidth − 2·screenMargin).
export function cardWidth(tokens, env) {
    const ex = tokens.expanded;
    const sw = (env && env.screenWidth) || 1920;
    const w = Math.floor(Math.min(ex.width, sw - 2 * ex.screenMargin));
    return Math.max(0, w - (w % 2));
}

// Expanded card: content-driven height clamped to [minHeight, maxHeight].
export function cardTarget(card, tokens, measure, env) {
    const ex = tokens.expanded;
    const f = tokens.font;
    const width = cardWidth(tokens, env);
    const inner = width - 2 * ex.paddingX;
    const gap = tokens.shape.partGap;
    let h = 2 * ex.paddingY;
    if (card.banner || card.hud) h += CARD_ROW_HEIGHT + gap;
    if (card.type === "idle") {
        h += lineHeight(f.titleSize);
        if (card.timers && card.timers.length) h += gap + CARD_BUTTON_HEIGHT;
    } else if (card.type === "list") {
        const rows = Math.min(card.list ? card.list.length : 0, 6);
        h += rows * CARD_ROW_HEIGHT;
        if (card.dismissAll) h += gap + CARD_BUTTON_HEIGHT;
    } else if (card.layout === "media") {
        const center = lineHeight(f.titleSize) + (card.content && card.content.subtitle ? lineHeight(f.subtitleSize) : 0);
        h += Math.max(tokens.media.expandedArtSize, center);
        if (card.content && card.content.progress >= 0) h += gap + tokens.hud.barHeight + lineHeight(f.subtitleSize);
        if (card.actions && card.actions.length) h += gap + MEDIA_BUTTON_HEIGHT;
    } else if (card.layout === "list") {
        const center = card.regions ? card.regions.center.length : 0;
        h += Math.min(center, 6) * CARD_ROW_HEIGHT;
        if ((card.actions && card.actions.length) || card.dismissAll) h += gap + CARD_BUTTON_HEIGHT;
    } else {
        let center = 0;
        const c = card.regions ? card.regions.center : [];
        for (let i = 0; i < c.length; i++)
            center += lineHeight(c[i].role === "subtitle" ? f.subtitleSize : f.titleSize);
        h += Math.max(CARD_LEADING, center);
        const b = card.regions ? card.regions.bottom : [];
        for (let i = 0; i < b.length; i++) {
            const s = b[i];
            if (s.type === "text") h += gap + wrapLines(s.value, inner, measure) * lineHeight(f.bodySize);
            else if (s.type === "progress") h += gap + tokens.hud.barHeight;
            else h += gap + square(tokens);
        }
        if ((card.actions && card.actions.length) || card.dismissAll) h += gap + CARD_BUTTON_HEIGHT;
    }
    if (card.overflow > 0) h += gap + CARD_ROW_HEIGHT;
    const height = Math.round(Math.max(ex.minHeight, Math.min(ex.maxHeight, h)));
    const radius = Math.min(ex.radius, width / 2, height / 2);
    return {
        width: width,
        height: height,
        radius: radius,
        innerRadius: Math.max(0, radius - ex.paddingX),
        parts: { leading: 0, center: 0, trailing: 0, titleWidth: 0, showSubtitle: false },
        contentHeight: h
    };
}

// The constant surface size for the host.
export function surfaceSize(tokens, screenWidth) {
    const ex = tokens.expanded;
    const sw = screenWidth || 1920;
    const shadowExtent = (tokens.shadow.color ? tokens.shadow.blur + Math.abs(tokens.shadow.offsetY) : 0);
    const menuHeight = MENU_MAX_ITEMS * MENU_ITEM_HEIGHT + 2 * MENU_PADDING;
    const expandedWidth = Math.min(ex.width, sw - 2 * ex.screenMargin);
    let ws = Math.min(sw, Math.ceil(1.06 * Math.max(expandedWidth,
        tokens.compact.maxWidth + 2 * (tokens.minimal.gap + tokens.minimal.maxWidth))) + 2 * shadowExtent);
    if ((ws % 2) !== (sw % 2)) ws = ws + 1 <= sw ? ws + 1 : ws - 1;
    // The context menu opens below the pill or below the tallest card.
    const hs = tokens.shape.topMargin +
        Math.ceil(1.06 * (Math.max(ex.maxHeight, tokens.shape.height) + 6 + menuHeight)) + shadowExtent;
    return { width: ws, height: hs };
}
