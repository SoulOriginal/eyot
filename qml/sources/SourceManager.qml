// SPDX-License-Identifier: GPL-3.0-or-later
//
// Loads the built-in sources (docs/sources.md). Each group directory below `baseUrl`
// (media, system, activity, devices, network, extras) lists its sources in manifest.json:
//
//   [ {"id": "clock", "file": "ClockWatch.qml"}, ... ]
//
// A missing or unreadable manifest is an empty group. A source is created only while
// settings.sources.<id>.enabled is not false and destroyed (its activities ended) when it is
// turned off. The manager hands every source the model and the settings, routes the model's
// notifications for "builtin:<id>" callers to that source, and merges the sources'
// environments into `environment` for the model.

pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    id: manager

    property var model: null
    property var settings: ({})
    // Directory holding the group directories; tests point it at fixtures.
    property url baseUrl: Qt.resolvedUrl(".")
    // function(url) → text, "" when missing. The host reads its embedded resources itself
    // (XMLHttpRequest refuses them); without it, XMLHttpRequest (tests, local files).
    property var readText: null
    property var groups: ["media", "system", "activity", "devices", "network", "extras"]

    // Merged environment of all live sources (status and privacy objects merged key by key).
    property var environment: ({})
    // Manifest entries {group, id, url} and the live sources by id.
    property var entries: []
    property var sources: ({})
    // Problems found while loading (also printed as warnings).
    property var problems: []

    readonly property var _idRe: /^[a-z][A-Za-z0-9]{0,31}$/
    readonly property var _fileRe: /^[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)*\.qml$/

    function _problem(text) {
        console.warn("eyot: sources: " + text);
        manager.problems = manager.problems.concat([text]);
    }

    function _read(url) {
        if (manager.readText)
            return String(manager.readText(url) || "");
        const xhr = new XMLHttpRequest();
        try {
            xhr.open("GET", url, false);
            xhr.send();
        } catch (e) {
            return "";
        }
        return xhr.responseText || "";
    }

    function _readManifest(group) {
        const text = manager._read(manager.baseUrl + group + "/manifest.json");
        if (text === "")
            return [];          // no manifest: an empty group
        let list;
        try {
            list = JSON.parse(text);
        } catch (e) {
            manager._problem(group + "/manifest.json: " + e.message);
            return [];
        }
        if (!Array.isArray(list)) {
            manager._problem(group + "/manifest.json: expected an array");
            return [];
        }
        const out = [];
        for (const e of list) {
            if (!e || typeof e.id !== "string" || !manager._idRe.test(e.id)
                    || typeof e.file !== "string" || !manager._fileRe.test(e.file)) {
                manager._problem(group + "/manifest.json: invalid entry " + JSON.stringify(e));
                continue;
            }
            out.push({ group: group, id: e.id, url: manager.baseUrl + group + "/" + e.file });
        }
        return out;
    }

    function loadManifests() {
        const all = [];
        const seen = {};
        for (const g of manager.groups) {
            for (const e of manager._readManifest(g)) {
                if (seen[e.id]) {
                    manager._problem("duplicate source id " + e.id + " in " + e.group);
                    continue;
                }
                seen[e.id] = true;
                all.push(e);
            }
        }
        manager.entries = all;
    }

    function wanted(id) {
        const s = manager.settings && manager.settings.sources ? manager.settings.sources[id] : null;
        return !(s && s.enabled === false);
    }

    function _create(entry) {
        const component = Qt.createComponent(entry.url);
        if (component.status !== Component.Ready) {
            manager._problem(entry.id + ": " + component.errorString().trim());
            return null;
        }
        // The source names itself (sourceId); the manifest id must match it.
        const created = component.createObject(manager, { model: manager.model, settings: manager.settings });
        const obj = created as EyotSource;
        if (!obj) {
            manager._problem(entry.id + ": cannot be created, or is not an EyotSource");
            if (created)
                created.destroy();
            return null;
        }
        if (obj.sourceId !== entry.id) {
            manager._problem(entry.id + ": the source calls itself " + obj.sourceId);
            obj.destroy();
            return null;
        }
        obj.environmentChanged.connect(manager.mergeEnvironment);
        return obj;
    }

    // Creates the sources that are on and destroys the ones turned off.
    function sync() {
        const live = Object.assign({}, manager.sources);
        let changed = false;
        for (const e of manager.entries) {
            const on = manager.wanted(e.id);
            if (on && !live[e.id]) {
                const obj = manager._create(e);
                if (obj) {
                    live[e.id] = obj;
                    changed = true;
                }
            } else if (!on && live[e.id]) {
                const obj = live[e.id];
                delete live[e.id];
                obj.endAll();
                obj.destroy();
                changed = true;
            }
        }
        if (changed) {
            manager.sources = live;
            manager.mergeEnvironment();
        }
    }

    function mergeEnvironment() {
        const out = {};
        for (const id of Object.keys(manager.sources).sort()) {
            const env = manager.sources[id].environment || {};
            for (const k of Object.keys(env)) {
                const v = env[k];
                if ((k === "status" || k === "privacy") && v && typeof v === "object")
                    out[k] = Object.assign(out[k] || {}, v);
                else
                    out[k] = v;
            }
        }
        if (JSON.stringify(out) !== JSON.stringify(manager.environment))
            manager.environment = out;
    }

    // The model's notifications for built-in callers.
    function _target(caller) {
        const prefix = "builtin:";
        return String(caller).indexOf(prefix) === 0 ? manager.sources[String(caller).substring(prefix.length)] : null;
    }
    function dispatchClosed(id, reason, caller) {
        const s = manager._target(caller);
        if (s)
            s.closed(id, reason);
    }
    function dispatchAction(id, actionId, caller) {
        const s = manager._target(caller);
        if (s)
            s.actionInvoked(id, actionId);
    }
    function dispatchWheel(id, steps, caller) {
        const s = manager._target(caller);
        if (s)
            s.wheel(id, steps);
    }

    onSettingsChanged: {
        for (const id of Object.keys(manager.sources))
            manager.sources[id].settings = manager.settings;
        manager.sync();
    }
    onModelChanged: {
        for (const id of Object.keys(manager.sources))
            manager.sources[id].model = manager.model;
    }

    Component.onCompleted: {
        manager.loadManifests();
        manager.sync();
    }
}
