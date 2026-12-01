// SPDX-License-Identifier: GPL-3.0-or-later
//
// Base type of a built-in source (docs/sources.md). A source publishes through the
// same model calls as a D-Bus client, as caller "builtin:<sourceId>", so every queue rule,
// limit and sanitising step applies to it as well. Its activity ids are
// "eyot.<sourceId>[.<localId>]"; the "eyot." prefix is reserved for built-in sources.
//
// SourceManager creates a source only while settings.sources.<sourceId>.enabled is not false,
// and sets `model` and `settings`. A source reads its options from `sourceSettings`; the user's
// priority for the source (settings.priorities.<sourceId>) and a `timeout` option, when set,
// override what the source asks for. What a source knows about the session (do not disturb,
// privacy indicators, status items, ...) goes into `environment`; the manager merges the
// environments of all sources into the model's.
//
// Notifications for the source's activities arrive as actionInvoked, closed and wheel.

import QtQuick

QtObject {
    id: source

    // ---- set by the source ---------------------------------------------------------------
    // Settings key and caller name: [a-z][A-Za-z0-9]{0,31}.
    required property string sourceId
    // Contribution to the model's environment, e.g. {dnd: true} or {status: {layout: "us"}}.
    property var environment: ({})

    // ---- set by SourceManager -------------------------------------------------------------
    property var model: null
    property var settings: ({})

    // ---- derived --------------------------------------------------------------------------
    readonly property string caller: "builtin:" + sourceId
    readonly property var sourceSettings: settings && settings.sources && settings.sources[sourceId]
                                          ? settings.sources[sourceId] : ({})
    readonly property bool enabled: sourceSettings.enabled !== false
    readonly property string priorityOverride: settings && settings.priorities && settings.priorities.sources
                                               && typeof settings.priorities.sources[sourceId] === "string"
                                               ? settings.priorities.sources[sourceId] : ""
    // Name of the last failed call's error (InvalidArgument, LimitReached, ...), "" after a success.
    property string lastError: ""

    signal actionInvoked(string id, string actionId)
    signal closed(string id, string reason)
    signal wheel(string id, int steps)

    function activityId(localId) {
        return "eyot." + source.sourceId + (localId ? "." + localId : "");
    }

    // The user's overrides on top of what the source asks for. `timeout` hides an activity;
    // a transient ignores `timeout` (`Flash`), so for a flash a positive timeout becomes its
    // `duration`, within the 0.5–10 s a transient allows.
    function withOverrides(props, transient) {
        const p = Object.assign({}, props || {});
        if (source.priorityOverride !== "")
            p.priority = source.priorityOverride;
        const t = source.sourceSettings.timeout;
        if (typeof t === "number" && isFinite(t)) {
            if (!transient)
                p.timeout = t;
            else if (t > 0)
                p.duration = Math.min(10, Math.max(0.5, t));
        }
        return p;
    }

    function _done(result) {
        source.lastError = source.model ? source.model.lastError : "NoModel";
        return result;
    }

    // Show(localId, props) → full id, or "" on failure (see lastError).
    function show(localId, props) {
        if (!source.model || !source.enabled)
            return "";
        const p = Object.assign(source.withOverrides(props), { id: source.activityId(localId) });
        return source._done(source.model.show(p, source.caller));
    }

    function update(localId, props) {
        if (!source.model || !source.enabled)
            return false;
        return source._done(source.model.update(source.activityId(localId), source.withOverrides(props),
                                                source.caller));
    }

    function end(localId, options) {
        if (!source.model)
            return false;
        return source._done(source.model.end(source.activityId(localId), options || {}, source.caller));
    }

    // A transient (HUD); returns its id.
    function flash(props) {
        if (!source.model || !source.enabled)
            return "";
        return source._done(source.model.flash(source.withOverrides(props, true), source.caller));
    }

    // Ends every ongoing activity of this source at once (turned off, unloaded).
    function endAll() {
        if (!source.model)
            return;
        const mine = source.model.list(source.caller);
        for (let i = 0; i < mine.length; ++i)
            source.model.end(String(mine[i].id), { dismissAfter: 0 }, source.caller);
    }
}
