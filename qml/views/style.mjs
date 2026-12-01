// SPDX-License-Identifier: GPL-3.0-or-later
//
// Turns a preset (resolved tokens) into the flat style object the island view
// binds to. Tokens may come nested ({shape: {height: 37}}) or flat ({"shape.height": 37}).
// Missing tokens take the values below; a colour or font token still set to "auto" (the
// host normally resolves those) is resolved here from `theme`
// ({background, foreground, accent, positive, negative, warning, fontFamily}) or, without a
// theme, from the fallbacks of the three-part preset.
//
// Pure module: no Qt imports.

// Values used when a token is missing: the three-part preset with its "auto"
// fallbacks spelled out.
const DEFAULTS = {
    "shape.height": 34, "shape.radius": "pill", "shape.topMargin": 6, "shape.attached": false,
    "shape.paddingX": 16, "shape.partGap": 12, "shape.contentInset": 6,
    "compact.partMinWidth": 52, "compact.maxWidth": 440, "compact.center": "clock",
    "compact.centerGap": 0, "compact.widthStep": 8, "compact.showTitle": true, "compact.showSubtitle": true,
    "minimal.size": 34, "minimal.maxWidth": 42, "minimal.gap": 6,
    "expanded.width": 408, "expanded.minHeight": 84, "expanded.maxHeight": 160, "expanded.radius": 28,
    "expanded.paddingX": 16, "expanded.paddingY": 16, "expanded.screenMargin": 11,
    "hud.width": 200, "hud.barHeight": 4, "ring.width": 3,
    "idle.mode": "threePart", "idle.pillWidth": 120, "idle.card": true,
    "color.background": "auto", "color.foreground": "auto", "color.foregroundDim": "auto",
    "color.accent": "auto", "color.positive": "auto", "color.negative": "auto", "color.warning": "auto",
    "color.micDot": "#ffff9f0a", "color.cameraDot": "#ff30d158", "color.screenDot": "#ff0a84ff",
    "color.blurFallback": "auto",
    "edge.width": 1, "edge.color": "auto", "edge.gradient": "none", "edge.keyline": "none",
    "edge.highlightTop": "#0fffffff",
    "blur.enabled": false,
    "shadow.color": "none", "shadow.blur": 0, "shadow.offsetY": 0,
    "font.family": "auto", "font.titleSize": 13, "font.titleWeight": 600, "font.subtitleSize": 12,
    "font.bodySize": 13, "font.tabularDigits": true,
    "threePart.left": "date", "threePart.center": "time", "threePart.right": "status",
    "threePart.dateFormat": "ddd, d MMMM", "threePart.timeFormat": "hh:mm", "threePart.locale": "",
    "threePart.dateSize": 13,
    "threePart.dateOpacity": 0.75, "threePart.timeSize": 16, "threePart.timeWeight": 600,
    "threePart.mirrorWidths": true, "threePart.align": "shape",
    "threePart.statusItems": ["privacy", "dnd", "battery", "layout"],
    "media.artRadius": 6, "media.expandedArtSize": 56, "media.eqBars": 4, "media.eqBarWidth": 3,
    "media.eqBarGap": 2, "media.eqMaxHeight": 12,
    "motion.springs": null, "motion.grow": "bouncy", "motion.shrink": "smooth", "motion.content": "smooth",
    "motion.hudInOut": "smooth", "motion.hudValue": "snappy", "motion.hover": "snappy", "motion.split": "bouncy",
    "motion.contentBlur": 12, "motion.contentScale": 0.92, "motion.contentDelay": 0.08,
    "motion.contentOutTimeScale": 0.5, "motion.hoverGrow": 0.035, "motion.pressScale": 0.97,
    "motion.gooRadius": 16, "motion.neckMinDuration": 0.27, "motion.stretchMax": 0.25
};

// "auto" fallbacks (three-part column, "fb" values) for a missing theme.
const AUTO_FALLBACK = {
    background: "#ff0c0c0c",
    foreground: "#ffeff0f1",
    accent: "#ff3daee9",
    positive: "#ff27ae60",
    negative: "#ffda4453",
    warning: "#fff67400",
    fontFamily: ""
};

const ROLE_KEYS = ["grow", "shrink", "content", "hudInOut", "hudValue", "hover", "split"];

/** Reads token `path` from nested or flat tokens; undefined when absent. */
export function token(tokens, path) {
    if (!tokens || typeof tokens !== "object")
        return undefined;
    if (Object.prototype.hasOwnProperty.call(tokens, path))
        return tokens[path];
    const dot = path.indexOf(".");
    const group = tokens[path.substring(0, dot)];
    if (group && typeof group === "object") {
        const key = path.substring(dot + 1);
        if (Object.prototype.hasOwnProperty.call(group, key))
            return group[key];
    }
    return undefined;
}

/** Parses #rgb, #rrggbb or #aarrggbb into {a, r, g, b} (0..255); null when invalid. */
export function parseColor(value) {
    if (typeof value !== "string")
        return null;
    let s = value.trim();
    if (s[0] !== "#")
        return null;
    s = s.substring(1);
    if (!/^[0-9a-fA-F]+$/.test(s))
        return null;
    if (s.length === 3)
        s = s[0] + s[0] + s[1] + s[1] + s[2] + s[2];
    if (s.length === 6)
        s = "ff" + s;
    if (s.length !== 8)
        return null;
    return {
        a: parseInt(s.substring(0, 2), 16),
        r: parseInt(s.substring(2, 4), 16),
        g: parseInt(s.substring(4, 6), 16),
        b: parseInt(s.substring(6, 8), 16)
    };
}

function hex2(n) {
    const v = Math.max(0, Math.min(255, Math.round(n)));
    return (v < 16 ? "0" : "") + v.toString(16);
}

/** Formats {a, r, g, b} as #aarrggbb. */
export function formatColor(c) {
    return "#" + hex2(c.a) + hex2(c.r) + hex2(c.g) + hex2(c.b);
}

/** The colour with its alpha replaced (alpha 0..1). */
export function withAlpha(value, alpha) {
    const c = parseColor(value);
    if (!c)
        return value;
    c.a = alpha * 255;
    return formatColor(c);
}

/** The colour with its alpha multiplied (factor 0..1). */
export function fadeColor(value, factor) {
    const c = parseColor(value);
    if (!c)
        return value;
    c.a = c.a * factor;
    return formatColor(c);
}

function themeColor(theme, key) {
    const v = theme && parseColor(theme[key]) ? theme[key] : AUTO_FALLBACK[key];
    return v;
}

function num(v, fallback, min, max) {
    const n = Number(v);
    if (!Number.isFinite(n))
        return fallback;
    return Math.max(min === undefined ? -Infinity : min, Math.min(max === undefined ? Infinity : max, n));
}

function colorToken(value, auto) {
    if (value === "auto")
        return auto;
    return parseColor(value) ? formatColor(parseColor(value)) : auto;
}

// optional colours: "none" (or invalid) -> "" (not drawn)
function optionalColor(value) {
    if (value === undefined || value === null || value === "none")
        return "";
    return parseColor(value) ? formatColor(parseColor(value)) : "";
}

function toArray(v) {
    if (Array.isArray(v))
        return v;
    if (v !== null && typeof v === "object" && typeof v.length === "number")
        return Array.prototype.slice.call(v);
    return null;
}

function gradientToken(value) {
    const list = value && typeof value === "object" ? toArray(value.stops) : null;
    if (!list)
        return null;
    const stops = [];
    for (const s of list) {
        let pos, col;
        if (toArray(s) && typeof s !== "string") {
            pos = s[0];
            col = s[1];
        } else if (s && typeof s === "object") {
            pos = s.position;
            col = s.color;
        }
        if (Number.isFinite(Number(pos)) && parseColor(col))
            stops.push({ position: Math.max(0, Math.min(1, Number(pos))), color: formatColor(parseColor(col)) });
    }
    if (stops.length < 2)
        return null;
    stops.sort((a, b) => a.position - b.position);
    return { angle: num(value.angle, 180), stops: stops };
}

/**
 * The style object for the view. `env` = {theme, blurAvailable}.
 */
export function resolve(preset, env) {
    const tokens = preset && preset.tokens && typeof preset.tokens === "object" ? preset.tokens : preset;
    const theme = env && env.theme ? env.theme : null;
    const t = path => {
        const v = token(tokens, path);
        return v === undefined ? DEFAULTS[path] : v;
    };

    const fgAuto = themeColor(theme, "foreground");
    const bgBase = themeColor(theme, "background");
    const fg = colorToken(t("color.foreground"), formatColor(parseColor(fgAuto)));
    const height = Math.round(num(t("shape.height"), 34, 16, 80));
    const radiusToken = t("shape.radius");
    const radius = radiusToken === "pill" || radiusToken === undefined
        ? height / 2 : Math.min(height / 2, num(radiusToken, height / 2, 0));
    const blurEnabled = t("blur.enabled") === true;
    const blurAvailable = !!(env && env.blurAvailable);
    const background = colorToken(t("color.background"), withAlpha(bgBase, 0xb8 / 255));
    const blurFallback = colorToken(t("color.blurFallback"), withAlpha(bgBase, 0xe6 / 255));
    const shadowColor = optionalColor(t("shadow.color"));
    const fontFamily = t("font.family");

    const springs = t("motion.springs");
    const roles = {};
    for (const r of ROLE_KEYS)
        roles[r] = t("motion." + r);

    return {
        shape: {
            height: height,
            radius: radius,
            topMargin: t("shape.attached") === true ? 0 : Math.round(num(t("shape.topMargin"), 6, 0, 200)),
            attached: t("shape.attached") === true,
            paddingX: num(t("shape.paddingX"), 16, 0, 80),
            partGap: num(t("shape.partGap"), 12, 0, 80),
            contentInset: num(t("shape.contentInset"), 6, 0, height / 2 - 4)
        },
        compact: {
            partMinWidth: num(t("compact.partMinWidth"), 52, 0, 400),
            maxWidth: num(t("compact.maxWidth"), 440, 60, 2000),
            center: ["none", "gap", "clock"].indexOf(t("compact.center")) >= 0 ? t("compact.center") : "none",
            centerGap: num(t("compact.centerGap"), 0, 0, 120),
            widthStep: Math.max(2, Math.round(num(t("compact.widthStep"), 8, 1, 64))),
            showTitle: t("compact.showTitle") !== false,
            showSubtitle: t("compact.showSubtitle") !== false
        },
        minimal: {
            size: num(t("minimal.size"), height, 16, 80),
            maxWidth: num(t("minimal.maxWidth"), height + 8, 16, 120),
            gap: num(t("minimal.gap"), 6, 0, 40)
        },
        expanded: {
            width: num(t("expanded.width"), 408, 160, 1200),
            minHeight: num(t("expanded.minHeight"), 84, height, 600),
            maxHeight: num(t("expanded.maxHeight"), 160, height, 800),
            radius: num(t("expanded.radius"), 28, 0, 120),
            paddingX: num(t("expanded.paddingX"), 16, 0, 80),
            paddingY: num(t("expanded.paddingY"), 16, 0, 80),
            screenMargin: num(t("expanded.screenMargin"), 11, 0, 200)
        },
        hud: {
            width: num(t("hud.width"), 200, 60, 800),
            barHeight: num(t("hud.barHeight"), 4, 1, 20)
        },
        ring: { width: num(t("ring.width"), 3, 1, 12) },
        idle: {
            mode: ["hidden", "pill", "clock", "threePart"].indexOf(t("idle.mode")) >= 0 ? t("idle.mode") : "hidden",
            pillWidth: num(t("idle.pillWidth"), 120, 20, 600),
            card: t("idle.card") !== false
        },
        color: {
            background: blurEnabled && !blurAvailable ? blurFallback : background,
            backgroundBlurred: background,
            blurFallback: blurFallback,
            foreground: fg,
            foregroundDim: colorToken(t("color.foregroundDim"), fadeColor(fg, 0.75)),
            accent: colorToken(t("color.accent"), formatColor(parseColor(themeColor(theme, "accent")))),
            positive: colorToken(t("color.positive"), formatColor(parseColor(themeColor(theme, "positive")))),
            negative: colorToken(t("color.negative"), formatColor(parseColor(themeColor(theme, "negative")))),
            warning: colorToken(t("color.warning"), formatColor(parseColor(themeColor(theme, "warning")))),
            micDot: colorToken(t("color.micDot"), "#ffff9f0a"),
            cameraDot: colorToken(t("color.cameraDot"), "#ff30d158"),
            screenDot: colorToken(t("color.screenDot"), "#ff0a84ff")
        },
        edge: {
            width: num(t("edge.width"), 1, 0, 8),
            color: colorToken(t("edge.color"), fadeColor(withAlpha(fg, 1), 0.10)),
            gradient: blurEnabled && !blurAvailable ? null : gradientToken(t("edge.gradient")),
            keyline: t("edge.keyline") === "activity",
            highlightTop: optionalColor(t("edge.highlightTop"))
        },
        blur: { enabled: blurEnabled, active: blurEnabled && blurAvailable },
        shadow: {
            color: shadowColor,
            blur: shadowColor ? num(t("shadow.blur"), 0, 0, 100) : 0,
            offsetY: shadowColor ? num(t("shadow.offsetY"), 0, -100, 100) : 0
        },
        font: {
            family: fontFamily === "auto" || typeof fontFamily !== "string"
                ? (theme && typeof theme.fontFamily === "string" ? theme.fontFamily : "") : fontFamily,
            titleSize: num(t("font.titleSize"), 13, 6, 48),
            titleWeight: num(t("font.titleWeight"), 600, 100, 900),
            subtitleSize: num(t("font.subtitleSize"), 12, 6, 48),
            bodySize: num(t("font.bodySize"), 13, 6, 48),
            tabularDigits: t("font.tabularDigits") !== false
        },
        threePart: {
            left: t("threePart.left"),
            center: t("threePart.center"),
            right: t("threePart.right"),
            dateFormat: String(t("threePart.dateFormat")),
            timeFormat: String(t("threePart.timeFormat")),
            locale: typeof t("threePart.locale") === "string" ? t("threePart.locale") : "",
            dateSize: num(t("threePart.dateSize"), 13, 6, 48),
            dateOpacity: num(t("threePart.dateOpacity"), 0.75, 0, 1),
            timeSize: num(t("threePart.timeSize"), 16, 6, 48),
            timeWeight: num(t("threePart.timeWeight"), 600, 100, 900),
            mirrorWidths: t("threePart.mirrorWidths") !== false,
            align: t("threePart.align") === "center" ? "center" : "shape",
            statusItems: toArray(t("threePart.statusItems")) || []
        },
        media: {
            artRadius: num(t("media.artRadius"), 6, 0, 40),
            expandedArtSize: num(t("media.expandedArtSize"), 56, 16, 128),
            eqBars: Math.round(num(t("media.eqBars"), 4, 0, 16)),
            eqBarWidth: num(t("media.eqBarWidth"), 3, 1, 10),
            eqBarGap: num(t("media.eqBarGap"), 2, 0, 10),
            eqMaxHeight: num(t("media.eqMaxHeight"), 12, 2, 40)
        },
        motion: {
            springs: springs && typeof springs === "object" ? springs : null,
            roles: roles,
            contentBlur: num(t("motion.contentBlur"), 12, 0, 64),
            contentScale: num(t("motion.contentScale"), 0.92, 0.5, 1),
            contentDelay: num(t("motion.contentDelay"), 0.08, 0, 1),
            contentOutTimeScale: num(t("motion.contentOutTimeScale"), 0.5, 0.1, 1),
            hoverGrow: num(t("motion.hoverGrow"), 0.035, 0, 0.1),
            pressScale: num(t("motion.pressScale"), 0.97, 0.9, 1),
            gooRadius: num(t("motion.gooRadius"), 16, 12, 20),
            neckMinDuration: num(t("motion.neckMinDuration"), 0.27, 0.25, 0.30),
            stretchMax: num(t("motion.stretchMax"), 0.25, 0, 0.4)
        }
    };
}
