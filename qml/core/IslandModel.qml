// SPDX-License-Identifier: GPL-3.0-or-later
//
// IslandModel: the state of the island and its single deadline timer.
// All rules live in ../logic/*.mjs; this object only holds the current world, calls the engine
// on events and turns the engine's effects into signals.
//
// Callers. `caller` is the identity of whoever calls: the D-Bus unique name of a client
// (":1.42") or "builtin:<source>" for a built-in source. The owner token is not this
// argument: it travels inside the dictionaries (`token` key, End option `token`) and is checked
// here.
//
// Methods (errors: show/flash return "", update/end return false, and lastError /
// lastErrorMessage name the D-Bus error without its prefix, e.g. "InvalidArgument"; on success
// both are ""):
//   show(props, caller) → id          props.id is the id argument ("" generates one)
//   update(id, props, caller) → bool
//   end(id, options, caller) → bool   options: {status, dismissAfter, final, token}
//   flash(props, caller) → id
//   list(caller) → [dict]             the caller's activities (List)
//   state() → {view, primary, secondary, expanded, pinned, paused, count}   (GetState)
//   capabilities() → {apiVersion, maxActions, kinds, contentTypes, features} (part of GetCapabilities;
//                                     features: "pill-only" in the pill-only mode)
//   handleUser(event)                 pointer and keyboard events from the view
//   dismissAll(force) → int           Closes every ongoing activity (`dismissed`, or its end
//                                     reason if ended); critical and sticky ones only with
//                                     force (after the user confirmed); returns how many closed
//   hasActivity(id) → bool            an ongoing activity or a transient with this id exists
//   disconnect(caller)                the caller left the bus (bound activities, listeners)
//   setPaused(untilMs)                restore or change the pause; 0 resumes
// Signals: actionInvoked(id, actionId, caller) and closed(id, reason, caller) once per
// listener (the creator and every connection that proved the token);
// stateChanged(state) when a GetState value changed; settingsRequested();
// wheelRequested(id, steps, caller) for built-in kind handlers (media volume);
// ignoredKeys(keys) for the debug log.
//
// presentation changes only on events (never per frame) and is replaced only when it differs.
// displayNow follows the clock only while a countdown text is visible, once per text change.

pragma ComponentBehavior: Bound

import QtQuick

import "../logic/engine.mjs" as Engine
import "../logic/deadlines.mjs" as Deadlines
import "../logic/schema.mjs" as Schema
import "../logic/tokens.mjs" as Tokens

QtObject {
    id: model

    // ---- inputs -----------------------------------------------------------------------------
    // Validated settings (schema.mjs validateSettings().value).
    property var settings: Schema.defaultSettings()
    // Resolved preset tokens (tokens.mjs resolveTokens().tokens).
    property var tokens: Tokens.defaultTokens("three-part")
    // {dnd, fullscreen, sharing, screenWidth, privacy: {microphone, camera, screen}, statusWidth}
    property var environment: ({})
    // function(absolutePath, "image"|"icon") → canonical path or "" to refuse. Optional.
    property var pathChecker: null
    // function() → Unix ms. Tests inject a fake clock; null = Date.now.
    property var clock: null
    // function(text, role) → px. null = FontMetrics with the token fonts.
    property var measure: null

    // ---- outputs ----------------------------------------------------------------------------
    readonly property var presentation: model._presentation
    readonly property real displayNow: model._displayNow
    readonly property real pausedUntil: model._world ? model._world.queue.pausedUntil : 0
    readonly property int activityCount: model._world ? model._world.queue.ongoing.length : 0
    // Absolute time the deadline timer is armed for (0 = stopped); for tests and diagnostics.
    readonly property real armedAt: model._armedAt
    property string lastError: ""
    property string lastErrorMessage: ""

    signal actionInvoked(string id, string actionId, string caller)
    signal closed(string id, string reason, string caller)
    signal stateChanged(var state)
    signal settingsRequested()
    signal wheelRequested(string id, int steps, string caller)
    signal ignoredKeys(var keys)
    // A host-managed timer ran out, whether or not it is on screen.
    signal timerFinished(string id)

    // ---- API --------------------------------------------------------------------------------
    function show(props, caller) {
        model._ensureWorld();
        const t = model._now();
        return model._call(Engine.apiShow(model._world, props, String(caller), t), t, "");
    }

    function update(id, props, caller) {
        model._ensureWorld();
        const t = model._now();
        return model._call(Engine.apiUpdate(model._world, String(id), props, String(caller), t), t, false);
    }

    function end(id, options, caller) {
        model._ensureWorld();
        const t = model._now();
        return model._call(Engine.apiEnd(model._world, String(id), options || {}, String(caller), t), t, false);
    }

    function flash(props, caller) {
        model._ensureWorld();
        const t = model._now();
        return model._call(Engine.apiFlash(model._world, props, String(caller), t), t, "");
    }

    function list(caller) {
        model._ensureWorld();
        return Engine.apiList(model._world, String(caller), model._now());
    }

    // Whether an ongoing activity or a transient has this id (Debug hook, built-in sources).
    function hasActivity(id) {
        model._ensureWorld();
        return Engine.hasActivity(model._world, String(id));
    }

    function state() {
        model._ensureWorld();
        return Engine.apiState(model._world, model._now());
    }

    // {apiVersion, maxActions, kinds, contentTypes} for GetCapabilities; the host adds
    // maxPayloadBytes and features.
    function capabilities() {
        return Engine.capabilities(model._world);
    }

    function handleUser(event) {
        model._ensureWorld();
        const t = model._now();
        model._commit(Engine.user(model._world, event, t), t);
    }

    function dismissAll(force) {
        model._ensureWorld();
        const t = model._now();
        return model._call(Engine.dismissAll(model._world, force === true, t), t, 0);
    }

    function disconnect(caller) {
        model._ensureWorld();
        const t = model._now();
        model._commit(Engine.disconnect(model._world, String(caller), t), t);
    }

    function setPaused(untilMs) {
        model._ensureWorld();
        const t = model._now();
        model._commit(Engine.setPaused(model._world, Number(untilMs) || 0, t), t);
    }

    // Applies due deadlines now; the timer calls it, tests may call it after moving the clock.
    function advance() {
        model._ensureWorld();
        const t = model._now();
        model._displayNow = t;
        model._commit(Engine.tick(model._world, t), t);
    }

    // Recomputes the presentation (for example after the fonts changed).
    function refresh() {
        model._ensureWorld();
        model._refresh(model._now());
    }

    onSettingsChanged: if (model._world) model._commit(Engine.setSettings(model._world, settings, model._now()), model._now())
    onTokensChanged: if (model._world) model._commit(Engine.setTokens(model._world, tokens, model._now()), model._now())
    onEnvironmentChanged: if (model._world) model._commit(Engine.setEnvironment(model._world, model._env(model._now()), model._now()), model._now())
    onPathCheckerChanged: if (model._world) model._world = Engine.setPathChecker(model._world, model.pathChecker)
    onMeasureChanged: if (model._world) model._refresh(model._now())

    Component.onCompleted: model._ensureWorld()

    // ---- private ----------------------------------------------------------------------------
    property var _world: null
    property var _presentation: null
    property string _presentationJson: ""
    property string _stateJson: ""
    property real _displayNow: 0
    property real _armedAt: 0

    function _now() {
        return model.clock ? Number(model.clock()) : Date.now();
    }

    // The world is created on completion, or by the first call if that comes earlier (the
    // completion handlers of a component run in no fixed order, and the host may call the
    // model from its own).
    function _ensureWorld() {
        if (model._world)
            return;
        const t = model._now();
        model._world = Engine.createWorld({ settings: settings, tokens: tokens, env: model._env(t),
                                          pathChecker: pathChecker });
        model._displayNow = t;
        model._refresh(t);
    }

    // Local clock text for the width of the clock parts, and the next date change.
    function _env(t) {
        const e = Object.assign({}, model.environment || {});
        const d = new Date(t);
        const tp = model.tokens && model.tokens.threePart ? model.tokens.threePart : {};
        const midnight = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime();
        e.clock = {
            timeText: Qt.formatDateTime(d, tp.timeFormat || "hh:mm"),
            dateText: Qt.formatDateTime(d, tp.dateFormat || "ddd, d MMMM"),
            nextDateChange: midnight
        };
        return e;
    }

    function _measureFn() {
        if (model.measure)
            return model.measure;
        return function (text, role) {
            const m = role === "subtitle" ? model._subtitleMetrics : role === "body" ? model._bodyMetrics
                    : role === "time" ? model._timeMetrics : role === "date" ? model._dateMetrics
                    : model._titleMetrics;
            return Math.ceil(m.advanceWidth(text));
        };
    }

    function _emit(effects) {
        for (let i = 0; i < effects.length; i++) {
            const e = effects[i];
            if (e.type === "closed") {
                for (let j = 0; j < e.listeners.length; j++)
                    model.closed(e.id, e.reason, e.listeners[j]);
            } else if (e.type === "action") {
                for (let j = 0; j < e.listeners.length; j++)
                    model.actionInvoked(e.id, e.actionId, e.listeners[j]);
            } else if (e.type === "wheel") {
                for (let j = 0; j < e.listeners.length; j++)
                    model.wheelRequested(e.id, e.steps, e.listeners[j]);
            } else if (e.type === "settings") {
                model.settingsRequested();
            } else if (e.type === "ignored") {
                model.ignoredKeys(e.keys);
            } else if (e.type === "timerFinished") {
                model.timerFinished(e.id);
            }
        }
    }

    function _call(r, t, failure) {
        if (r.error) {
            model.lastError = r.error;
            model.lastErrorMessage = r.message || "";
            return failure;
        }
        model.lastError = "";
        model.lastErrorMessage = "";
        model._commit(r, t);
        return r.result;
    }

    function _commit(r, t) {
        model._world = r.world;
        model._refresh(t);
        model._emit(r.effects || []);
    }

    function _refresh(t) {
        if (!model._world)
            return;
        // The clock text may have changed since the last event (minute, date).
        model._world = Engine.withEnvironment(model._world, model._env(t));
        const p = Engine.present(model._world, t, model._measureFn());
        const json = JSON.stringify(p);
        if (json !== model._presentationJson) {
            model._presentationJson = json;
            model._presentation = p;
        }
        const s = Engine.apiState(model._world, t);
        const sj = JSON.stringify(s);
        if (sj !== model._stateJson) {
            const first = model._stateJson === "";
            model._stateJson = sj;
            if (!first)
                model.stateChanged(s);
        }
        model._arm(t);
    }

    function _arm(t) {
        const a = Deadlines.nextDeadline(model._world, t);
        const b = Deadlines.nextDisplayTick(model._presentation, t);
        let at = a > 0 && (b <= 0 || a <= b) ? a : b;
        if (at > 0 && at <= t)
            at = t + 1;                                 // overdue: fire on the next turn
        if (at <= 0) {
            model._armedAt = 0;
            model._deadlineTimer.stop();
            return;
        }
        model._armedAt = at;
        model._deadlineTimer.interval = Math.max(1, Math.min(at - t, 2147483647));
        model._deadlineTimer.restart();
    }

    // The one deadline timer: non-repeating, armed to the nearest deadline.
    property Timer _deadlineTimer: Timer {
        repeat: false
        onTriggered: model.advance()
    }

    property FontMetrics _titleMetrics: FontMetrics {
        font.family: model.tokens.font.family
        font.pixelSize: model.tokens.font.titleSize
        font.weight: model.tokens.font.titleWeight
    }
    property FontMetrics _subtitleMetrics: FontMetrics {
        font.family: model.tokens.font.family
        font.pixelSize: model.tokens.font.subtitleSize
    }
    property FontMetrics _bodyMetrics: FontMetrics {
        font.family: model.tokens.font.family
        font.pixelSize: model.tokens.font.bodySize
    }
    property FontMetrics _timeMetrics: FontMetrics {
        font.family: model.tokens.font.family
        font.pixelSize: model.tokens.threePart.timeSize
        font.weight: model.tokens.threePart.timeWeight
    }
    property FontMetrics _dateMetrics: FontMetrics {
        font.family: model.tokens.font.family
        font.pixelSize: model.tokens.threePart.dateSize
    }
}
