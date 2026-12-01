// SPDX-License-Identifier: GPL-3.0-or-later
//
// The island on one surface: one main shape (idle pill, compact pill, HUD or card)
// that morphs width, height and radius together on one spring, always exactly centred and growing
// from the top centre, plus up to two detached circles that split off and merge back through a
// viscous shader that exists only during the transition. Content changes dissolve (opacity,
// scale, blur only while running); same-layout updates change in place. At rest nothing runs.
//
// Inputs: `presentation` (what to show, see the contract in docs), `preset` (tokens),
// `theme` (colours and font for "auto" tokens), `animationFactor`, `animationsEnabled`,
// `animationStyle` (off, simple, smooth, expressive: which effects run).
// Outputs: `userEvent(event)`, `shapeRects` (current shapes, every frame), `maskRects` and
// `blurRects` (change only at the start and the end of a transition), `passRects` (where
// clicks go through to the panel widget beneath).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../components"
import "../logic/motion/motion.mjs" as Motion
import "style.mjs" as Style
import "slots.mjs" as Slots
import "layout.mjs" as Layout
import "morph.mjs" as Morph

Item {
    id: view

    // ---- inputs ------------------------------------------------------------------------
    property var presentation: ({ view: "idle" })
    property var preset: null
    property var theme: null
    property real animationFactor: 1
    property bool animationsEnabled: true
    property bool overshoot: true
    property bool reduceMotion: false
    property string animationStyle: "expressive"   // unknown values mean expressive
    property bool blurAvailable: false
    property var now: null                 // Date or ms: fixed time for previews; null = live clocks
    property string localeName: ""         // the language of dates and times; "" = threePart.locale, else the system's
    property real screenWidth: width
    property real devicePixelRatio: 1
    // The island's centre in this item when the surface sits on a panel widget's anchor
    // (-1 = the middle). Every shape is kept inside the item (shapeCentre).
    property real anchorX: -1
    // The widget beneath takes the clicks on the island at rest and on the clock of a compact
    // pill (an anchor with clickThrough): see passRects.
    property bool passThrough: false
    property bool hidePrivate: false       // hidden while sharing the screen
    property int clockEpoch: 0             // bumped when the wall clock jumped: re-arm the clocks
    property var spectrum: null            // media spectrum {running, levels} or null
    property int equaliserTimeout: 30000   // ms the equaliser moves; 0 = no limit
    property bool onBattery: false         // the equaliser draws fewer frames on battery

    signal userEvent(var event)

    // ---- outputs -----------------------------------------------------------------------
    readonly property var shapeRects: currentRects()
    property var restRects: []
    property var maskRects: []
    property var blurRects: []
    property var passRects: []
    readonly property bool geometryRunning: mp.running
                                            || c0t.running || c0w.running || c1t.running || c1w.running
                                            || goo0.running || goo1.running || besideR.running || besideL.running
    // the content of a card in motion is cut by the rounded shape (a mask layer, only meanwhile)
    readonly property bool contentMasked: (mp.running || mainStack.busy)
                                          && (_view === "expanded" || _prevView === "expanded")
    readonly property bool transitioning: geometryRunning || mainStack.busy || circleStack0.busy || circleStack1.busy
    readonly property int runningAnimations: [mp, c0t, c0w, c1t, c1w, cue, goo0, goo1, besideR, besideL]
                                             .filter(a => a.running).length
                                             + (mainStack.busy ? 1 : 0) + (circleStack0.busy ? 1 : 0)
                                             + (circleStack1.busy ? 1 : 0)
    readonly property string shownView: _view
    readonly property bool gooVisible: gooLoader.active && gooLoader.status === Loader.Ready && !_gooBroken
    // split and merge without the viscous shader: the style has none or it failed to load
    readonly property bool plainSplit: _gooBroken || !mo.features.goo

    // ---- style and motion --------------------------------------------------------------
    readonly property var st: Style.resolve(preset, { theme: theme, blurAvailable: blurAvailable })
    // dates and times in the preview's language, else the preset's (threePart.locale), else the system's
    readonly property string clockLocale: localeName !== "" ? localeName : st.threePart.locale
    readonly property var mo: Motion.options({
        springs: st.motion.springs,
        roles: st.motion.roles,
        factor: animationFactor,
        enabled: animationsEnabled,
        reduce: reduceMotion,
        overshoot: overshoot,
        style: animationStyle
    })
    readonly property real px: 1 / Math.max(1, devicePixelRatio)

    // ---- state ---------------------------------------------------------------------------
    property string _view: "idle"
    property string _idleMode: "hidden"
    property string _prevView: "idle"
    property bool _applied: false
    property bool _gooBroken: false
    property var _circleActs: [null, null]
    // shared element: {slot, from, to: {x, y, size, radius}, hFrom, incoming} while the leading
    // icon or art flies between the pill and the card
    property var _shared: null
    property var _primaryAccent: ""
    property var _hudLast: null
    // context menu: {id, target, items: [{id, label, target}]} and its rectangle
    property var _menu: null
    property rect _menuRect: Qt.rect(0, 0, 0, 0)
    readonly property int menuItemHeight: 30
    readonly property int menuPadding: 6
    readonly property int menuWidth: 240

    // geometry springs: the main shape morphs on one progress spring (morph.mjs), so width,
    // height and radius stay in step; the circles have their own
    SpringValue {
        id: mp
        pixel: 1e-9
        onSettled: view.rebaseMorph()
    }
    property var _morph: ({ from: { w: 0, h: 0, r: 0 }, to: { w: 0, h: 0, r: 0 }, p0: 0, p1: 1 })
    // the shape now, in one binding so that width, height and radius never mix two morphs
    readonly property var _shapeNow: Morph.shapeAt(_morph, Morph.progress(_morph, mp.value))
    SpringValue { id: c0t; pixel: 0.002 }       // circle travel 0 (absorbed) .. 1 (detached)
    SpringValue { id: c0w; pixel: view.px }
    SpringValue { id: c1t; pixel: 0.002 }
    SpringValue { id: c1w; pixel: view.px }
    SpringValue { id: cue; value: 1; target: 1; pixel: 0.0005 }
    // room a detached circle takes beside the main shape (its gap and width), right (circle 0)
    // and left (circle 1): near a surface edge the island moves aside by it, on the circle's
    // own curve
    SpringValue { id: besideR; pixel: view.px }
    SpringValue { id: besideL; pixel: view.px }

    // viscous neck and motion stretch of each circle, scheduled per split or merge
    property real k0: 0
    property real k1: 0
    property real s0: 0
    property real s1: 0
    ParallelAnimation {
        id: goo0
        SequentialAnimation {
            NumberAnimation { id: goo0K; target: view; property: "k0"; easing.type: Easing.OutQuad }
            PauseAnimation { id: goo0Hold; duration: 0 }
            NumberAnimation { id: goo0KDown; target: view; property: "k0"; to: 0; easing.type: Easing.InOutQuad }
        }
        SequentialAnimation {
            NumberAnimation { id: goo0S1; target: view; property: "s0"; easing.type: Easing.OutQuad }
            NumberAnimation { id: goo0S2; target: view; property: "s0"; to: 0; easing.type: Easing.InOutQuad }
        }
    }
    ParallelAnimation {
        id: goo1
        SequentialAnimation {
            NumberAnimation { id: goo1K; target: view; property: "k1"; easing.type: Easing.OutQuad }
            PauseAnimation { id: goo1Hold; duration: 0 }
            NumberAnimation { id: goo1KDown; target: view; property: "k1"; to: 0; easing.type: Easing.InOutQuad }
        }
        SequentialAnimation {
            NumberAnimation { id: goo1S1; target: view; property: "s1"; easing.type: Easing.OutQuad }
            NumberAnimation { id: goo1S2; target: view; property: "s1"; to: 0; easing.type: Easing.InOutQuad }
        }
    }

    // ---- the clock -----------------------------------------------------
    // One non-repeating timer armed to the next minute boundary (second, if a shown format has
    // seconds), running only while a clock is on screen and the time is live.
    readonly property bool clockShown: visible && (
        (_view === "idle" && (_idleMode === "threePart" || _idleMode === "clock"))
        || ((_view === "compact" || _view === "minimal") && st.compact.center === "clock")
        || (_view === "expanded" && presentation !== null && presentation.idleCard === true))
    readonly property bool clockSeconds: /s/.test(String(st.threePart.timeFormat + st.threePart.dateFormat).replace(/'[^']*'/g, ""))
    ClockSource {
        id: clockSource
        now: view.now !== null && view.now !== undefined ? Number(view.now) : view._liveNow
    }
    property double _liveNow: Date.now()
    function armClock() {
        if (!clockShown || (now !== null && now !== undefined)) {
            clockTick.stop();
            return;
        }
        _liveNow = Date.now();
        const step = clockSeconds ? 1000 : 60000;
        clockTick.interval = step - (_liveNow % step) + 30;
        clockTick.restart();
    }
    onClockShownChanged: armClock()
    onClockSecondsChanged: armClock()
    onNowChanged: armClock()
    onClockEpochChanged: armClock()
    Timer {
        id: clockTick
        repeat: false
        onTriggered: view.armClock()
    }

    // ---- current geometry (bound, rounded to device pixels) --------------------------
    readonly property real islandTop: st.shape.topMargin
    // width in even and height in whole device pixels on every frame: both edges move together
    // and nothing is drawn between pixels
    readonly property real mainW: Layout.snapEven(Math.max(0, _shapeNow.w), devicePixelRatio)
    readonly property real mainH: Layout.snap(Math.max(0, _shapeNow.h), devicePixelRatio)
    // the main shape's centre relative to the island's centre: a three-part capsule that keeps
    // its centre part on the island's centre sits off it; 0 for every other shape
    readonly property real mainDx: Number(_shapeNow.dx) || 0
    readonly property real mainX: Layout.snap(mainCentre() - mainW / 2, devicePixelRatio)
    readonly property real mainR: Layout.clampRadius(_shapeNow.r, mainW, mainH)
    readonly property real mainOpacity: mainH > 0 ? Math.max(0, Math.min(1, mainW / mainH)) : 0
    readonly property real circleH: st.minimal.size
    readonly property real circleY: Layout.snap(islandTop + (st.shape.height - circleH) / 2, devicePixelRatio)

    // The centre of a shape of width w: the middle, or the anchor clamped so that it fits.
    function shapeCentre(w: real): real {
        return Layout.shapeCentre(width, w, anchorX, 0, Layout.besideReach(st, []));
    }
    // The centre of the main shape now (with its offset).
    function mainCentre(): real {
        return Layout.shapeCentre(width, mainW, anchorX, mainDx, liveReach);
    }
    // The width the island needs around its centre at rest: the shape and, off centre, as much
    // again on the other side (what a panel widget keeps free).
    readonly property real restReach: mainW + 2 * Math.abs(mainDx)

    // what the hover cue may add on each side of a resting shape of width w in view v
    function cueRoom(v, w) {
        const cues = (v === "idle" || v === "compact" || v === "minimal") && mo.features.cues;
        return cues ? Math.ceil(w * st.motion.hoverGrow / 2) : 0;
    }
    // how far the circles move the main shape now (by a screen edge; 0 elsewhere)
    readonly property real circleShift: {
        if (anchorX < 0)
            return 0;
        const bare = Layout.besideReach(st, []);
        const grow = liveReach.left - bare.left - Math.max(0, besideL.value);
        return mainCentre() - Layout.shapeCentre(width, mainW, anchorX, mainDx, { left: bare.left + grow, right: bare.right + grow });
    }
    // the shadow and the circles beside the main shape now (near a surface edge the island moves
    // towards the middle as a circle comes out)
    readonly property var liveReach: {
        const s = Layout.besideReach(st, []);
        const r = { left: s.left + Math.max(0, besideL.value), right: s.right + Math.max(0, besideR.value) };
        // and what the hover cue adds on each side: kept free beside a pill, and while a cue
        // still shrinks back on a shape that left the pill (a card opening under the pointer)
        const scale = Math.max(cueAllowed && mo.features.cues ? 1 + st.motion.hoverGrow : 1, cue.value);
        const grow = scale > 1 ? Math.ceil(mainW * (scale - 1) / 2) : 0;
        return { left: r.left + grow, right: r.right + grow };
    }

    function circleCentre(side, travel, cw) {
        const c = mainCentre();
        const absorbed = c + side * (mainW / 2 - cw / 2);
        const rest = c + side * (mainW / 2 + st.minimal.gap + cw / 2);
        return absorbed + travel * (rest - absorbed);
    }
    readonly property real c0W: Layout.snap(Math.max(0, c0w.value), devicePixelRatio)
    readonly property real c0X: Layout.snap(circleCentre(1, c0t.value, c0W) - c0W / 2, devicePixelRatio)
    readonly property real c1W: Layout.snap(Math.max(0, c1w.value), devicePixelRatio)
    readonly property real c1X: Layout.snap(circleCentre(-1, c1t.value, c1W) - c1W / 2, devicePixelRatio)
    // a circle exists while it travels or rests out; absorbed and at rest it is gone, whatever
    // residue its spring holds (no bump left on the shape after a merge)
    readonly property bool c0Present: c0t.running || (c0t.target > 0.5 && c0t.value > 0.001 && _circleActs[0] !== null)
    readonly property bool c1Present: c1t.running || (c1t.target > 0.5 && c1t.value > 0.001 && _circleActs[1] !== null)

    // A card or the menu lies over windows: without blur behind it, its fill is made at least
    // `cardOpacity` opaque so that window content does not show through; the pill keeps the
    // preset's fill. During expansion the opacity follows the shape's height.
    readonly property real cardOpacity: 0.96
    readonly property real fillAlpha: {
        const c = Style.parseColor(st.color.background);
        return c ? c.a / 255 : 1;
    }
    readonly property bool denseCards: !st.blur.active && fillAlpha < cardOpacity
    readonly property real cardProgress: denseCards
        ? Math.max(0, Math.min(1, (mainH - st.shape.height) / Math.max(1, st.expanded.minHeight - st.shape.height))) : 0
    readonly property color fillColor: cardProgress <= 0 ? st.color.background
        : Style.withAlpha(st.color.background, fillAlpha + (cardOpacity - fillAlpha) * cardProgress)
    readonly property color menuColor: denseCards ? Style.withAlpha(st.color.background, cardOpacity) : st.color.background
    readonly property color edgeColor: st.edge.keyline && _primaryAccent !== ""
                                       ? Style.withAlpha(_primaryAccent, 0.4) : st.edge.color

    function currentRects() {
        const out = [];
        if (mainW >= 1 && mainH >= 1)
            out.push({ x: mainX, y: islandTop, width: mainW, height: mainH, radius: mainR });
        if (c0Present && c0W >= 1)
            out.push({ x: c0X, y: circleY, width: c0W, height: circleH, radius: circleH / 2 });
        if (c1Present && c1W >= 1)
            out.push({ x: c1X, y: circleY, width: c1W, height: circleH, radius: circleH / 2 });
        return out;
    }

    // ---- applying a presentation ---------------------------------------------------------
    onPresentationChanged: schedule()
    onStChanged: schedule()
    onWidthChanged: schedule()
    onAnchorXChanged: schedule()
    onPassThroughChanged: schedule()
    onScreenWidthChanged: schedule()
    onMoChanged: schedule()
    // inputs of the shown content: applied to it in place (the same content key) at once
    onEqualiserTimeoutChanged: schedule()
    onSpectrumChanged: schedule()
    onOnBatteryChanged: schedule()
    onGeometryRunningChanged: if (!geometryRunning) finishTransition()
    Component.onCompleted: apply()

    function schedule() {
        Qt.callLater(view.apply);
    }

    function viewName(p) {
        const v = p && typeof p.view === "string" ? p.view : "idle";
        return ["idle", "compact", "minimal", "expanded", "hud", "hidden"].indexOf(v) >= 0 ? v : "idle";
    }

    function apply() {
        const p = presentation || {};
        const v = viewName(p);
        const animate = _applied && mo.factor > 0;
        const before = mainStack.current;
        const hBefore = mainH;
        const shapeBefore = { w: mainW, h: mainH, r: mainR, dx: mainDx };
        const viewBefore = _view;
        const fixedNow = now === null || now === undefined ? null : Number(now);
        if (v !== _view) {
            _prevView = _view;
            _view = v;
        }
        const from = currentRects();
        const primary = p.primary || null;
        // the keyline follows what the main shape draws: a HUD shown in place of the primary
        // tints with its own accent (none for volume/brightness), not the primary's
        const keyed = p.hudInPlace || primary;
        _primaryAccent = keyed && typeof keyed.accent === "string" && keyed.accent.charAt(0) === "#" ? keyed.accent : "";

        // circles: minimal shows the secondaries, a HUD shows the primary; none in the
        // pill-only mode, where nothing leaves the pill
        const pillOnly = p.mode === "pill";
        let circles = [];
        if (v === "minimal" && !pillOnly)
            circles = (p.secondaries || []).slice(0, 2);
        else if (v === "hud" && !pillOnly) {
            circles = (p.secondaries || []).slice(0, 2);
            if (circles.length === 0 && primary && p.transient)
                circles = [primary];
        }
        // the surface holds the main shape, its shadow and the circles beside it: a wide
        // pill shrinks and elides its text; when even a short pill leaves no room, the circles
        // stay in
        let room = Layout.mainRoom(st, width, anchorX, circles.length);
        if (circles.length > 0 && room < Layout.minPillWidth(st)) {
            circles = [];
            room = Layout.mainRoom(st, width, anchorX, 0);
        }

        // main content and its rest size (tdx: offset of a capsule that keeps its centre part on
        // the island's centre)
        const shapeH = st.shape.height;
        let tw = 0, th = shapeH, tr = st.shape.radius, tdx = 0;
        let clockW = 0;
        let item = null;
        _idleMode = typeof p.idleMode === "string" && p.idleMode !== "" ? p.idleMode : st.idle.mode;
        if (v === "idle") {
            const m = _idleMode;
            if (m === "threePart" || m === "clock") {
                item = mainStack.present(idleContent, {
                    st: st, mode: m, status: p.status || {}, fixedNow: fixedNow, clock: clockSource,
                    localeName: clockLocale, motionOptions: mo
                }, "idle|" + m, animate);
                if (m === "clock") {
                    tw = Layout.clockWidth(st, item.centerWidth);
                } else {
                    const tp = Layout.threePartWidth(st, item.leftWidth, item.centerWidth, item.rightWidth);
                    item.sideWidth = tp.side;
                    tw = tp.width;
                    tdx = tp.offset;
                }
            } else {
                mainStack.present(null, {}, "idle|" + m, animate);
                tw = m === "pill" ? Layout.even(st.idle.pillWidth) : 0;
            }
        } else if ((v === "compact" || v === "minimal") && primary) {
            item = mainStack.present(compactContent, {
                st: st, activity: primary, fixedNow: fixedNow, clock: clockSource, localeName: clockLocale,
                motionOptions: mo, hud: p.hudInPlace || null,
                spectrum: spectrum, equaliserTimeout: equaliserTimeout, onBattery: onBattery,
                inlineActions: Slots.toArray(primary.inline) || [], queueCount: Number(p.queueCount) || 0
            }, Slots.contentKey("compact", primary, st.compact.center), animate);
            // rows lay out their children only when polished: lay out now, so that a HUD shown in
            // place is measured with its own width and never drawn over the text for a frame
            item.layoutNow();
            const cw = Layout.compactWidth(Layout.withCompactMax(st, room), item.leadingWidth, item.trailingWidth, item.centerWidth);
            item.leadingPart = cw.leading;
            item.trailingPart = cw.trailing;
            tw = cw.width;
            clockW = item.centerWidth;
        } else if (v === "hud" && (p.transient || primary)) {
            const t = p.transient || primary;
            const key = Slots.contentKey("hud", t);
            const sameHud = mainStack.currentKey === key;
            item = mainStack.present(hudContent, {
                st: st, activity: t, fixedNow: fixedNow, motionOptions: mo
            }, key, animate);
            tw = Math.min(Layout.even(Math.max(item.implicitWidth, shapeH * 2)), room);
            // The same value at a limit again nudges the bar (the presenter counts it in
            // `nudge`; without it, a repeated limit value with a new `updated` time)
            const hm = Slots.hudModel(t);
            const last = _hudLast;
            if (sameHud && last && (typeof t.nudge === "number" ? t.nudge > last.nudge
                    : hm.value >= 0 && (hm.value <= 0 || hm.value >= 1)
                      && Math.abs(last.value - hm.value) < 1e-6 && t.updated !== last.updated))
                item.nudge();
            _hudLast = { value: hm.value, updated: t.updated, nudge: typeof t.nudge === "number" ? t.nudge : 0 };
        } else if (v === "expanded") {
            // the candidates card has no activity of its own
            const list = Slots.toArray(p.listCard);
            const card = list ? null : (p.card || primary);
            const idleCard = !list && (p.idleCard === true || !card);
            const key = list ? "card|list" : idleCard ? "card|idle" : Slots.contentKey("card", card, p.expandMode || "");
            item = mainStack.present(cardContent, {
                st: st, activity: idleCard || list ? null : card, idleCard: idleCard, listItems: list,
                idleTimers: p.idleTimers || [5, 15, 25],
                overflow: list ? 0 : p.overflow || (card && card.overflow) || 0,
                fixedNow: fixedNow, clock: clockSource, localeName: clockLocale, motionOptions: mo,
                hidePrivate: hidePrivate, cardRadius: st.expanded.radius,
                hud: p.hudInPlace || null, banner: p.banner || null, privacyDots: privacyDots,
                dismissAllButton: !!(p.dismissAll && p.dismissAll.button),
                spectrum: spectrum, equaliserTimeout: equaliserTimeout, onBattery: onBattery
            }, key, animate);
            tw = Math.min(Layout.cardWidth(st, screenWidth), room);
            item.width = tw;
            th = Layout.cardHeight(st, item.contentHeight);
            tr = st.expanded.radius;
        } else {
            // hidden, or nothing to show
            mainStack.present(null, {}, "none", animate);
            tw = 0;
        }
        if (item) {
            item.width = tw;
            item.height = th;
        }
        tr = tw > 0 ? Math.min(tr, th / 2, tw / 2) : shapeH / 2;

        const circleTargets = [];
        const acts = [null, null];
        for (let i = 0; i < 2; ++i) {
            const act = circles[i] || null;
            const stack = i === 0 ? circleStack0 : circleStack1;
            const travel = i === 0 ? c0t : c1t;
            const cwSpring = i === 0 ? c0w : c1w;
            let cw = cwSpring.target > 0 ? cwSpring.target : st.minimal.size;
            if (act) {
                const it = stack.present(circleContent, {
                    st: st, activity: act, fixedNow: fixedNow, motionOptions: mo
                }, Slots.contentKey("circle", act), animate);
                cw = Layout.circleWidth(st, it.contentWidth);
                it.width = cw;
                it.height = st.minimal.size;
                circleTargets.push({ w: cw, side: i === 0 ? 1 : -1 });
            } else {
                stack.clear(animate);
            }
            const wasOut = travel.target > 0.5;
            const goesOut = act !== null;
            // a circle absorbed and at rest has nothing to move: its width spring stays still
            // (it used to grow from 0 under the pill at every change, keeping the view busy)
            const absorbed = !goesOut && !wasOut && !travel.running;
            if (!animate) {
                travel.jump(goesOut ? 1 : 0);
                cwSpring.jump(goesOut ? cw : 0);
            } else if (absorbed) {
                if (cwSpring.running || cwSpring.value !== 0)
                    cwSpring.jump(0);
            } else {
                if (goesOut && cwSpring.value <= 0)
                    cwSpring.jump(cw);
                else
                    cwSpring.setTarget(cw, cw > cwSpring.value ? "grow" : "shrink", mo);
                if (goesOut !== wasOut) {
                    travel.moveTo(goesOut ? 1 : 0, "split", mo);
                    startGoo(i, goesOut, cw);
                }
            }
            // the room the circle takes beside the main shape (only an island off the middle uses it)
            const beside = act ? st.minimal.gap + cw : 0;
            const besideSpring = i === 0 ? besideR : besideL;
            // on the circle's own curve: the island makes room exactly as fast as the circle needs it
            if (!animate || anchorX < 0)
                besideSpring.jump(beside);
            else
                besideSpring.setTarget(beside, "split", mo);
            acts[i] = act;
        }
        _circleActs = acts;

        // the shared picture and the shared clock fly to where the new content will rest: with
        // the circles known, an island by a screen edge rests where they leave it room
        if (item !== before) {
            startShared(before, item, hBefore, th, animate);
            startClockFlight(before, item, { w: tw, h: th, r: tr, dx: tdx, circles: circleTargets }, animate);
        }
        // A pill's content follows the shape's width while it widens or narrows: its
        // leading part stays at the left edge and its trailing part at the right edge, and the
        // text is cut where the trailing part begins, instead of the whole content being laid
        // out at the new width at once and cut by both edges until the shape catches up. The
        // positions above (shared element, clock) are taken at the rest width `tw`.
        if (item && item.followsShape === true) {
            item.layoutWidth = tw;
            item.width = Qt.binding(() => mainContent.width);
        }

        // the main shape: one spring for width, height and radius, grow or shrink by its area;
        // HUD in/out (from hidden the island grows out of a zero-width pill of full
        // height)
        const shapeTo = { w: tw, h: th, r: tr, dx: tdx };
        const hudChange = _prevView === "hud" || v === "hud";
        const morphRole = hudChange ? "hudInOut" : (tw * th > shapeBefore.w * shapeBefore.h ? "grow" : "shrink");
        if (!animate) {
            setMorph({ from: shapeTo, to: shapeTo, p0: 0, p1: 1 });
            mp.jump(1);
        } else {
            morphTo(shapeBefore, shapeTo, morphRole);
        }
        // a card opening, closing or changing: the old content leaves in the first third of the
        // morph, the new one comes in over the last two thirds once the shape has room
        if (animate && item && item !== before && mo.features.staggered
                && (v === "expanded" || viewBefore === "expanded")) {
            const base = mainStack.dissolveTimings();
            const room = Morph.roomFraction(shapeBefore, shapeTo, base.scale, v === "expanded"
                                            ? { w: 2 * st.expanded.paddingX, h: st.expanded.paddingY } : null);
            const curve = Motion.roleCurve(morphRole, 0, mo);
            mainStack.retime(Morph.cardDissolve(base, Motion.profile(morphRole, mo).duration * mo.factor * 1000,
                                                room > 0 ? Motion.timeToReach(curve, room) : 0));
        }
        if (v === "idle" || v === "hidden" || v === "expanded")
            cue.setTarget(1, "hover", mo);

        // input mask and blur region: union / intersection now, exact rest shape at the end
        const to = Layout.restRects(st, width, { w: tw, h: th, r: tr, dx: tdx }, circleTargets, anchorX, cueRoom(v, tw));
        // clicks through to the widget beneath: the target's rest shape or its clock
        const pass = passThrough && tw >= 1 ? Layout.maskRects(Layout.passRects(st, v, to[0], clockW), 1) : [];
        if (!Layout.sameRects(pass, passRects))
            passRects = pass;

        // the context menu below the pill or the card, part of the shapes while open
        const items = p.menu && Slots.toArray(p.menu.items) ? Slots.toArray(p.menu.items) : [];
        _menu = items.length > 0 && v !== "hidden" ? { id: p.menu.id || "", items: items } : null;
        if (_menu) {
            const mwidth = Math.min(menuWidth, Layout.even(width - 2));
            const r = { x: Math.round(shapeCentre(mwidth) - mwidth / 2), y: islandTop + th + st.minimal.gap, width: mwidth,
                        height: items.length * menuItemHeight + 2 * menuPadding, radius: 14 };
            _menuRect = Qt.rect(r.x, r.y, r.width, r.height);
            to.push(r);
        }
        restRects = to;
        if (geometryRunning) {
            setMask(Layout.maskRects(Layout.unionRects(from, to), 1),
                    Layout.maskRects(Layout.intersectRects(from, to), 0));
        } else {
            finishTransition();
        }
        // nothing moves or dissolves: the shared clock is where it belongs already
        if (_clockFlight && clockSettled)
            endClockFlight(false);
        _applied = true;
    }

    function setMask(mask, blur) {
        if (!Layout.sameRects(mask, maskRects))
            maskRects = mask;
        if (!Layout.sameRects(blur, blurRects))
            blurRects = blur;
    }

    // ---- the morph of the main shape (morph.mjs) -------------------------------------------
    function setMorph(m) {
        _morph = m;
    }
    // A new rest shape: from rest a fresh morph, in flight one that keeps the velocity.
    function morphTo(current, target, role) {
        if (mp.running && Morph.sameShape(_morph.to, target, 1e-6))
            return;
        if (!mp.running && Morph.sameShape(current, target, px)) {
            setMorph({ from: target, to: target, p0: 0, p1: 1 });
            mp.jump(1);
            return;
        }
        const r = Morph.retarget(_morph, mp.value, mp.running, current, target);
        setMorph(r.morph);
        mp.moveTo(r.p, role, mo);
    }
    // at rest the morph starts over at 0..1, with the same shape
    function rebaseMorph() {
        const t = _morph.to;
        setMorph({ from: t, to: t, p0: 0, p1: 1 });
        mp.jump(1);
    }

    function finishTransition() {
        endShared();
        // circles merged back: travel, width and neck exactly zero once everything rests
        if (!c0t.running && (c0t.target <= 0.5 || _circleActs[0] === null)) {
            c0t.jump(0);
            c0w.jump(0);
            k0 = 0;
            s0 = 0;
        }
        if (!c1t.running && (c1t.target <= 0.5 || _circleActs[1] === null)) {
            c1t.jump(0);
            c1w.jump(0);
            k1 = 0;
            s1 = 0;
        }
        setMask(Layout.maskRects(restRects, 1), Layout.maskRects(restRects, 0));
    }

    // ---- shared element ---------------------------------------------------------------
    // When the pill opens into the card of the same activity (or the card closes into its pill)
    // and both show the same leading icon or art, that picture moves and scales from one place
    // to the other with the height spring of the shape instead of dissolving. Both contents
    // hide their copy meanwhile. Positions are fixed in the view: content is centred, and the
    // centre of the shape never moves.
    function startShared(outgoing, incoming, hFrom, hTo, animate) {
        endShared();
        if (!animate || !mo.features.shared || !outgoing || !incoming
                || typeof outgoing.sharedElement !== "function" || typeof incoming.sharedElement !== "function")
            return;
        const a = outgoing.sharedElement();
        const b = incoming.sharedElement();
        if (!a || !b || a.id !== b.id || !Slots.sameSlot(a.slot, b.slot) || Math.abs(hTo - hFrom) < 1)
            return;
        outgoing.sharedHidden = true;
        incoming.sharedHidden = true;
        _shared = {
            slot: b.slot,
            from: { x: shapeCentre(outgoing.width) - outgoing.width / 2 + a.x, y: islandTop + a.y, size: a.size, radius: a.radius },
            to: { x: shapeCentre(incoming.width) - incoming.width / 2 + b.x, y: islandTop + b.y, size: b.size, radius: b.radius },
            // where the picture sits in the incoming content (it lands there, wherever the
            // content is when the flight ends: a new target meanwhile moves it)
            bx: b.x,
            by: b.y,
            hFrom: hFrom,
            incoming: incoming
        };
    }

    function endShared() {
        if (!_shared)
            return;
        const incoming = _shared.incoming;
        _shared = null;
        if (incoming && mainStack.current === incoming)
            incoming.sharedHidden = false;
    }

    // progress of the flight: the height spring's, so the picture keeps pace with the shape
    readonly property real sharedProgress: {
        if (!_shared)
            return 0;
        const span = _morph.to.h - _shared.hFrom;
        return Math.abs(span) < 1 ? 1 : Math.max(-0.2, Math.min(1.2, (mainH - _shared.hFrom) / span));
    }
    function sharedLerp(key) {
        if (!_shared)
            return 0;
        // x and y land on the incoming content as it is now (a HUD or a longer title arriving
        // during the flight moves the content; a destination taken at the start would leave the
        // picture behind and make it jump at the end)
        const inc = _shared.incoming;
        const to = key === "x" && inc ? mainX + inc.x + _shared.bx
                 : key === "y" && inc ? islandTop + inc.y + _shared.by
                 : _shared.to[key];
        return _shared.from[key] + (to - _shared.from[key]) * sharedProgress;
    }

    // ---- the shared clock -------------------------------------------------------
    // When the content changes from one that shows the clock time to another that shows it too
    // (idle three-part or clock ↔ a compact pill with the clock in its middle), the time is not
    // dissolved: both contents hide their copy and the view draws one clock that moves from the
    // old place to the new one with the main shape's spring, until the shape and the dissolve
    // have settled. So there is always exactly one clock on the island, never two half-faded
    // ones, and a clock that stays where it is does not flicker.
    property var _clockFlight: null
    function startClockFlight(outgoing, incoming, shapeTo, animate) {
        const prev = _clockFlight;
        const b = animate && mo.features.shared && incoming && typeof incoming.clockElement === "function"
                  ? incoming.clockElement() : null;
        if (!b) {
            endClockFlight(true);
            return;
        }
        let fromX, fromY;
        if (prev) {
            // a flight in progress goes on from where the clock is now
            fromX = clockFlier.x;
            fromY = clockFlier.y;
            if (prev.incoming && prev.incoming !== incoming)
                prev.incoming.clockHidden = true;
        } else {
            const a = outgoing && typeof outgoing.clockElement === "function" ? outgoing.clockElement() : null;
            if (!a)
                return;
            fromX = mainCentre() - outgoing.width / 2 + a.x;
            fromY = islandTop + a.y;
            outgoing.clockHidden = true;
        }
        incoming.clockHidden = true;
        const room = cueRoom(_view, shapeTo.w);
        const beside = Layout.besideReach(st, shapeTo.circles || []);
        const bare = Layout.besideReach(st, []);
        const toCentre = Layout.shapeCentre(width, shapeTo.w, anchorX, shapeTo.dx,
                                            { left: beside.left + room, right: beside.right + room });
        // how far the circles move the island at rest (by a screen edge): while they come out
        // the clock follows the island's slide instead of staying behind (clockShift)
        const shift = toCentre - Layout.shapeCentre(width, shapeTo.w, anchorX, shapeTo.dx,
                                                    { left: bare.left + room, right: bare.right + room });
        _clockFlight = { fromX: fromX, fromY: fromY, toX: toCentre - shapeTo.w / 2 + b.x, toY: islandTop + b.y,
                         shift: shift, incoming: incoming };
    }
    // `keepOutgoing`: the clock goes away with its content (dissolves) instead of jumping back
    function endClockFlight(keepOutgoing) {
        const f = _clockFlight;
        if (!f)
            return;
        _clockFlight = null;
        if (f.incoming && (keepOutgoing || mainStack.current === f.incoming))
            f.incoming.clockHidden = false;
    }
    readonly property bool clockSettled: !geometryRunning && !mainStack.busy
    onClockSettledChanged: if (clockSettled) endClockFlight(false)
    // progress of the flight: the main shape's, so the clock keeps pace with it
    readonly property real clockProgress: {
        if (!_clockFlight || !mp.running)
            return 1;
        return Math.max(-0.2, Math.min(1.2, Morph.progress(_morph, mp.value)));
    }

    // neck and stretch of a split (out) or merge (in). The goo radius k grows while the
    // circle approaches the contact point, so the neck forms there, then falls to 0: after a
    // split the neck snaps (k below the final gap) no earlier than neckMinDuration after
    // contact; after a merge the bulge sinks into the pill. k is 0 when the shader hands over
    // to the plain shapes, so both show the same geometry.
    function startGoo(i, out, cw) {
        const anim = i === 0 ? goo0 : goo1;
        const kUp = i === 0 ? goo0K : goo1K;
        const hold = i === 0 ? goo0Hold : goo1Hold;
        const kDown = i === 0 ? goo0KDown : goo1KDown;
        const stretchUp = i === 0 ? goo0S1 : goo1S1;
        const stretchDown = i === 0 ? goo0S2 : goo1S2;
        const curve = Motion.roleCurve("split", 0, mo);
        const kNow = i === 0 ? k0 : k1;
        anim.stop();
        if (curve.instant || !mo.features.goo) {
            // (the stretch animations had the names of the properties here: setting the left
            // circle's stretch threw, and the rest of the presentation was never applied)
            if (i === 0) { view.k0 = 0; view.s0 = 0; } else { view.k1 = 0; view.s1 = 0; }
            return;
        }
        const g = st.motion.gooRadius;
        const gap = st.minimal.gap;
        const neck = st.motion.neckMinDuration * 1000 * mo.factor;
        kUp.from = kNow;
        kUp.to = g;
        if (out) {
            // contact: the circle's inner edge passes the pill's edge
            const tc = Motion.timeToReach(curve, cw / (cw + gap));
            kUp.duration = Math.max(1, Math.round(tc));
            hold.duration = 0;
            kDown.duration = Math.round(neck * g / Math.max(1, g - gap));
        } else {
            // contact on the way in, then the circle sinks until about 95 % of the travel
            const tc = Motion.timeToReach(curve, gap / (cw + gap));
            const sunk = Motion.timeToReach(curve, 0.95);
            kUp.duration = Math.max(1, Math.round(Math.max(tc, neck * 0.5)));
            hold.duration = 0;
            kDown.duration = Math.max(80, Math.round(sunk - kUp.duration));
        }
        const vp = Motion.velocityProfile(curve);
        stretchUp.from = 0;
        stretchUp.to = mo.features.stretch ? st.motion.stretchMax : 0;
        stretchUp.duration = Math.max(1, Math.round(vp.peakMs));
        stretchDown.duration = Math.max(1, Math.round(vp.stopMs - vp.peakMs));
        anim.start();
    }

    // ---- hover and press cues ------------------------------------------------------
    readonly property bool cueAllowed: _view === "idle" || _view === "compact" || _view === "minimal"
    function updateCue() {
        if (!cueAllowed || !mo.features.cues) {
            cue.setTarget(1, "hover", mo);
            return;
        }
        const c0 = _circleMouse0, c1 = _circleMouse1;
        const pressed = mainMouse.pressed || (c0 !== null && c0.pressed) || (c1 !== null && c1.pressed);
        const hovered = mainHover.hovered || (c0 !== null && c0.containsMouse) || (c1 !== null && c1.containsMouse);
        cue.setTarget(pressed ? st.motion.pressScale : hovered ? 1 + st.motion.hoverGrow : 1, "hover", mo);
    }
    onCueAllowedChanged: updateCue()

    function mainActivityId() {
        const p = presentation || {};
        if (_view === "expanded")
            return p.card ? p.card.id : (p.idleCard ? "" : (p.primary ? p.primary.id : ""));
        if (_view === "hud")
            return p.transient ? p.transient.id : "";
        return p.primary ? p.primary.id : "";
    }
    // events for IslandModel.handleUser: hover {target, id}, leave {}, click {button, target, id},
    // rightClick {target, id}, wheel {target, id, angleDelta, pixelDelta, shift}, action
    // {id, actionId}, key {key}; target is pill (also idle and HUD), circle or card
    function target() {
        return _view === "expanded" ? "card" : "pill";
    }
    function emitClick(button, tgt, id) {
        if (button === Qt.RightButton)
            userEvent({ type: "rightClick", target: tgt, id: id || "" });
        else
            userEvent({ type: "click", button: button === Qt.MiddleButton ? "middle" : "left", target: tgt, id: id || "" });
    }
    function emitWheel(wheel, tgt, id) {
        userEvent({ type: "wheel", target: tgt, id: id || "",
                    angleDelta: { x: wheel.angleDelta.x, y: wheel.angleDelta.y },
                    pixelDelta: { x: wheel.pixelDelta.x, y: wheel.pixelDelta.y },
                    shift: (wheel.modifiers & Qt.ShiftModifier) !== 0 });
    }
    property bool _anyHovered: false
    function hoverChanged(hovered, tgt, id) {
        updateCue();
        const c0 = _circleMouse0, c1 = _circleMouse1;
        const any = mainHover.hovered || (c0 !== null && c0.containsMouse) || (c1 !== null && c1.containsMouse)
                    || menuHover.hovered;
        if (hovered)
            userEvent({ type: "hover", target: tgt, id: id || "" });
        else if (!any && _anyHovered)
            userEvent({ type: "leave" });
        _anyHovered = any;
    }

    // ---- drawing -------------------------------------------------------------------------
    Item {
        id: island
        objectName: "island"
        anchors.fill: parent
        // the hover and press cues grow the island from the top centre of its main shape:
        // the surface's middle only when the island is centred (on a panel widget's anchor it
        // grew towards the middle and was cut at the surface edge)
        transform: Scale {
            origin.x: view.mainCentre()
            origin.y: view.islandTop
            xScale: cue.value
            yScale: cue.value
        }

        ShapeBody {
            id: mainBody
            visible: !view.gooVisible && view.mainW >= 0.5 && view.mainH >= 0.5
            opacity: view.mainOpacity
            x: view.mainX
            y: view.islandTop
            width: view.mainW
            height: view.mainH
            radius: view.mainR
            attached: view.st.shape.attached
            fill: view.fillColor
            edgeColor: view.edgeColor
            edgeWidth: view.st.edge.width
            gradient: view.st.edge.gradient
            highlight: view.st.edge.highlightTop !== "" ? view.st.edge.highlightTop : "transparent"
            shadowColor: view.st.shadow.color !== "" ? view.st.shadow.color : "transparent"
            shadowBlur: view.st.shadow.blur
            shadowOffsetY: view.st.shadow.offsetY
            pixel: view.px
        }

        Repeater {
            model: 2
            ShapeBody {
                required property int index
                readonly property bool present: index === 0 ? view.c0Present : view.c1Present
                readonly property real travel: index === 0 ? c0t.value : c1t.value
                // without the shader the circle slides out from under the pill and fades in
                z: view.plainSplit ? -1 : 0
                visible: present && (view.plainSplit ? true : !view.gooVisible && travel >= 0.999)
                opacity: view.plainSplit ? Math.max(0, Math.min(1, travel)) : 1
                x: index === 0 ? view.c0X : view.c1X
                y: view.circleY
                width: index === 0 ? view.c0W : view.c1W
                height: view.circleH
                radius: view.circleH / 2
                fill: view.fillColor
                edgeColor: view.edgeColor
                edgeWidth: view.st.edge.width
                gradient: view.st.edge.gradient
                highlight: view.st.edge.highlightTop !== "" ? view.st.edge.highlightTop : "transparent"
                shadowColor: view.st.shadow.color !== "" ? view.st.shadow.color : "transparent"
                shadowBlur: view.st.shadow.blur
                shadowOffsetY: view.st.shadow.offsetY
                pixel: view.px
            }
        }

        // viscous split and merge: loaded only while a circle travels or its neck changes
        // (the shape places itself on the band of the island, see GooShape)
        Loader {
            id: gooLoader
            active: !view.plainSplit && view.mo.factor > 0
                    && (c0t.running || c1t.running || goo0.running || goo1.running)
            sourceComponent: GooShape {
                mainArea: Qt.rect(view.mainX, view.islandTop, view.mainW, view.mainH)
                mainRadius: view.mainR
                attached: view.st.shape.attached ? 1 : 0
                circleAreaA: view.c0Present ? Qt.rect(view.c0X, view.circleY, view.c0W, view.circleH) : Qt.rect(0, 0, 0, 0)
                circleAreaB: view.c1Present ? Qt.rect(view.c1X, view.circleY, view.c1W, view.circleH) : Qt.rect(0, 0, 0, 0)
                kA: view.k0
                kB: view.k1
                stretchA: Qt.point(1 + view.s0, 1 / (1 + view.s0))
                stretchB: Qt.point(1 + view.s1, 1 / (1 + view.s1))
                fillColor: view.fillColor
                edgeColor: view.edgeColor
                edgeWidth: view.st.edge.width
                highlightColor: view.st.edge.highlightTop !== "" ? view.st.edge.highlightTop : "transparent"
                shadowColor: view.st.shadow.color !== "" ? view.st.shadow.color : "transparent"
                shadowBlur: view.st.shadow.blur
                shadowOffsetY: view.st.shadow.offsetY
                aa: view.px
                opacity: view.mainOpacity
                onStatusChanged: if (status === ShaderEffect.Error) {
                    console.warn("eyot: viscous split shader unavailable, using a cross-fade:", log);
                    view._gooBroken = true;
                }
            }
        }

        // content of the main shape, clipped to its current rectangle; while a card morphs, cut
        // by the rounded shape itself through a mask layer that exists only then
        Item {
            id: mainContent
            objectName: "mainContent"
            x: view.mainX
            y: view.islandTop
            width: view.mainW
            height: view.mainH
            clip: true
            opacity: view.mainOpacity
            layer.enabled: view.contentMasked
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: contentMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1
                autoPaddingEnabled: false
            }
            Rectangle {
                id: contentMask
                anchors.fill: parent
                radius: view.mainR
                antialiasing: true
                color: "white"
                visible: false
                layer.enabled: view.contentMasked
            }
            // The pointer over the main shape, here on the parent of its content: a hover-enabled
            // child (a card button, a list row) takes the hover from items beneath it, never
            // from its parents, so the card stays hovered over its own buttons.
            HoverHandler {
                id: mainHover
                enabled: mainMouse.enabled
                onHoveredChanged: view.hoverChanged(hovered, view.target(), view.mainActivityId())
            }
            ContentStack {
                id: mainStack
                objectName: "mainStack"
                anchors.fill: parent
                scaleOrigin: Item.Top
                motionOptions: view.mo
                motionTokens: view.st.motion
            }
        }

        Item {
            x: view.c0X
            y: view.circleY
            width: view.c0W
            height: view.circleH
            visible: view.c0Present
            z: view.plainSplit ? -1 : 0
            ContentStack {
                id: circleStack0
                anchors.fill: parent
                motionOptions: view.mo
                motionTokens: view.st.motion
            }
        }
        Item {
            x: view.c1X
            y: view.circleY
            width: view.c1W
            height: view.circleH
            visible: view.c1Present
            z: view.plainSplit ? -1 : 0
            ContentStack {
                id: circleStack1
                anchors.fill: parent
                motionOptions: view.mo
                motionTokens: view.st.motion
            }
        }

        Row {
            id: dotsRow
            readonly property bool inCard: view._view === "expanded"
            readonly property real rightEdge: Math.max(view.mainX + view.mainW, view.c0Present ? view.c0X + view.c0W : 0)
            // a card draws them itself, at the end of its title line inside the safe area
            visible: view.privacyDots.length > 0 && !view.dotsInCluster && !inCard && view._view !== "hidden" && view.mainW >= 1
            opacity: view.mainOpacity
            spacing: 4
            x: inCard ? Layout.snap(view.mainX + (view.mainW - width) / 2, view.devicePixelRatio)
                      : Math.round(rightEdge + view.st.minimal.gap)
            y: inCard ? view.islandTop + Math.max(2, Math.round((view.st.expanded.paddingY - 6) / 2))
                      : view.islandTop + Math.round((view.st.shape.height - 6) / 2)
            Repeater {
                model: view.privacyDots
                Rectangle {
                    required property var modelData
                    width: 6
                    height: 6
                    radius: 3
                    color: modelData.color
                    Accessible.role: Accessible.Indicator
                    Accessible.name: modelData.name
                }
            }
        }

        // the shared clock in flight: the same text and font as the contents' clocks
        ClockText {
            id: clockFlier
            objectName: "clockFlier"
            readonly property var flight: view._clockFlight
            visible: flight !== null
            opacity: view.mainOpacity
            // the circles' slide by a screen edge moves the clock with the island (flight.shift is
            // that slide at rest, already in toX)
            readonly property real toX: flight ? flight.toX - (flight.shift || 0) + view.circleShift : 0
            x: flight ? Layout.snap(flight.fromX + (toX - flight.fromX) * view.clockProgress, view.devicePixelRatio) : 0
            y: flight ? Layout.snap(flight.fromY + (flight.toY - flight.fromY) * view.clockProgress, view.devicePixelRatio) : 0
            format: view.st.threePart.timeFormat
            now: clockSource.now
            localeName: view.clockLocale
            color: view.st.color.foreground
            font.pixelSize: view.st.threePart.timeSize
            font.weight: view.st.threePart.timeWeight
            font.family: view.st.font.family
            font.features: { "tnum": 1 }
        }

        // the shared element in flight
        SlotItem {
            id: sharedFlier
            objectName: "sharedFlier"
            visible: view._shared !== null
            opacity: view.mainOpacity
            x: Layout.snap(view.sharedLerp("x"), view.devicePixelRatio)
            y: Layout.snap(view.sharedLerp("y"), view.devicePixelRatio)
            size: Math.max(1, view.sharedLerp("size"))
            imageRadius: Math.max(0, view.sharedLerp("radius"))
            slot: view._shared ? view._shared.slot : null
            st: view.st
            accentColor: view._primaryAccent !== "" ? view._primaryAccent : view.st.color.accent
            motionOptions: view.mo
            spin: false
        }

        // ---- input ---------------------------------------------------------------------
        MouseArea {
            id: mainMouse
            x: view.mainX
            y: view.islandTop
            width: view.mainW
            height: view.mainH
            z: -1
            enabled: view.mainW >= 1 && view._view !== "hidden"
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            onPressedChanged: view.updateCue()
            onClicked: mouse => view.emitClick(mouse.button, view.target(), view.mainActivityId())
            onWheel: wheel => view.emitWheel(wheel, view.target(), view.mainActivityId())
        }
        Repeater {
            model: 2
            MouseArea {
                id: circleArea
                required property int index
                readonly property var activity: view._circleActs[index]
                x: index === 0 ? view.c0X : view.c1X
                y: view.circleY
                width: index === 0 ? view.c0W : view.c1W
                height: view.circleH
                enabled: activity !== null && (index === 0 ? c0t.target > 0.5 : c1t.target > 0.5)
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                Accessible.role: Accessible.Button
                Accessible.name: activity ? String(activity.title || activity.id) : ""
                onPressedChanged: view.updateCue()
                onClicked: mouse => view.emitClick(mouse.button, "circle", activity ? activity.id : "")
                onWheel: wheel => view.emitWheel(wheel, "circle", activity ? activity.id : "")
                onContainsMouseChanged: view.hoverChanged(containsMouse, "circle", activity ? activity.id : "")
                Component.onCompleted: {
                    if (index === 0) view._circleMouse0 = circleArea; else view._circleMouse1 = circleArea;
                }
            }
        }
    }

    // ---- privacy dots ---------------------------------------------------------------
    // Host chrome, whatever the queue shows: microphone, camera and screen capture. Just outside
    // the trailing edge of the pill line (after the right circle), or at the end of a card's title line;
    // the idle three-part capsule shows them in its status cluster instead.
    readonly property var privacyDots: {
        const s = presentation && presentation.status ? presentation.status : null;
        if (!s || s.dots === false)
            return [];
        const out = [];
        if (s.mic === true)
            out.push({ color: st.color.micDot, name: qsTr("Microphone in use") });
        if (s.camera === true)
            out.push({ color: st.color.cameraDot, name: qsTr("Camera in use") });
        if (s.screen === true)
            out.push({ color: st.color.screenDot, name: qsTr("Screen is being captured") });
        return out;
    }
    readonly property bool dotsInCluster: _view === "idle" && _idleMode === "threePart"
                                          && st.threePart.statusItems.indexOf("privacy") >= 0
                                          && [st.threePart.left, st.threePart.center, st.threePart.right].indexOf("status") >= 0
    // ---- context menu: drawn inside the surface below the pill or the card ----------
    /** The translated label of a menu item (the presenter's labels are English). */
    function menuLabel(item) {
        if (!item)
            return "";
        switch (String(item.id)) {
        case "dismiss": return qsTr("Dismiss “%1”").arg(String(item.title || item.target || ""));
        case "dismissAll": return qsTr("Dismiss all");
        case "dismissAllConfirm": return qsTr("Also dismiss %n important", "", Number(item.count) || 0);
        case "cancel": return qsTr("Keep them");
        case "swap": return qsTr("Swap with circle");
        case "pause": return qsTr("Hide for 1 hour");
        case "settings": return qsTr("Settings…");
        case "next": return qsTr("Next activity");
        }
        // "action": the activity's own label
        return String(item.label || item.actionId || item.id);
    }
    Rectangle {
        id: menuPanel
        visible: view._menu !== null
        x: view._menuRect.x
        y: view._menuRect.y
        width: view._menuRect.width
        height: view._menuRect.height
        radius: 14
        color: view.menuColor
        border.width: view.st.edge.width
        border.color: view.st.edge.color
        opacity: visible ? 1 : 0
        Behavior on opacity {
            enabled: view.mo.factor > 0
            NumberAnimation { duration: Math.round(120 * view.mo.factor) }
        }
        HoverHandler {
            id: menuHover
            onHoveredChanged: view.hoverChanged(hovered, "menu", "")
        }
        Column {
            x: 0
            y: view.menuPadding
            width: parent.width
            Repeater {
                model: view._menu ? view._menu.items : []
                MouseArea {
                    id: menuItem
                    required property var modelData
                    width: parent.width
                    height: view.menuItemHeight
                    hoverEnabled: true
                    Accessible.role: Accessible.MenuItem
                    Accessible.name: view.menuLabel(modelData)
                    onClicked: view.userEvent({ type: "menu", item: String(modelData.id),
                                                id: String(modelData.target || (view._menu ? view._menu.id : "")),
                                                actionId: String(modelData.actionId || "") })
                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: view.menuPadding
                        anchors.rightMargin: view.menuPadding
                        radius: 8
                        color: view.st.color.foreground
                        opacity: menuItem.pressed ? 0.16 : menuItem.containsMouse ? 0.08 : 0
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 18
                        width: parent.width - 36
                        text: view.menuLabel(menuItem.modelData)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: view.st.color.foreground
                        font.family: view.st.font.family
                        font.pixelSize: view.st.font.bodySize
                    }
                }
            }
        }
    }

    // the circle areas (created by the Repeater), for the cue
    property MouseArea _circleMouse0: null
    property MouseArea _circleMouse1: null

    // card actions and the overflow row
    Connections {
        target: mainStack.current
        ignoreUnknownSignals: true
        function onAction(actionId) {
            view.userEvent({ type: "action", id: view.mainActivityId(), actionId: actionId });
        }
        // the count of the other activities in the pill-only mode: the next one
        function onCountActivated() {
            view.userEvent({ type: "click", button: "left", target: "pill", id: view.mainActivityId(), zone: "count" });
        }
        function onOverflowActivated() {
            view.userEvent({ type: "click", button: "left", target: "card", id: view.mainActivityId(), zone: "overflow" });
        }
        // a row of the candidates card, or the banner of a critical alert: that activity
        function onSelected(id) {
            view.userEvent({ type: "select", id: id });
        }
        function onBannerActivated(id) {
            view.userEvent({ type: "select", id: id });
        }
        // The presenter keeps critical and sticky ones and asks in the menu below the card
        function onDismissAllRequested() {
            view.userEvent({ type: "dismissAll", target: "card" });
        }
        function onContentHeightChanged() {
            view.schedule();
        }
        function onLeadingWidthChanged() {
            view.schedule();
        }
        function onTrailingWidthChanged() {
            view.schedule();
        }
        function onCenterWidthChanged() {
            view.schedule();
        }
        function onLeftWidthChanged() {
            view.schedule();
        }
        function onRightWidthChanged() {
            view.schedule();
        }
    }

    Keys.onEscapePressed: userEvent({ type: "key", key: "Escape" })

    Component { id: idleContent; IdleContent {} }
    Component { id: compactContent; CompactContent {} }
    Component { id: hudContent; HudContent {} }
    Component { id: cardContent; CardContent {} }
    Component { id: circleContent; CircleContent {} }
}
