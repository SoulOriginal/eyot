// SPDX-License-Identifier: GPL-3.0-or-later
//
// The window's working copy of settings.json and the user's presets (settingsmodel.mjs), the
// values the pages bind to, and Apply / Reset / Defaults. File access goes through `backend`
// (C++ SettingsBackend).

import QtQuick
import "settingsmodel.mjs" as Model
import "fields.mjs" as Fields
import "../host/config.mjs" as Config

QtObject {
    id: store

    required property var backend
    property var state: Model.createState({})

    readonly property var effective: Model.effectiveSettings(state)
    readonly property var settings: effective.value
    readonly property var tokenValues: Model.tokenValues(state)
    readonly property bool dirty: Model.isDirty(state)
    readonly property var presets: Model.presetList(state)
    readonly property string activePreset: tokenValues.presetId
    // Resolved tokens for the preview, exactly as the host resolves them.
    readonly property var previewTokens: Config.tokens(settings, Model.hostPresets(state),
                                                       backend ? backend.plasmaTheme : null).tokens

    // Last result shown in the window's message bar: {text, type: positive|warning|error|information}.
    property var message: null

    function notify(text, type) {
        store.message = { text: text, type: type || "information" };
    }

    function load() {
        store.state = Model.createState(Config.plain(store.backend.readAll()));
    }

    // A file changed on disk (by hand or by another window): reload unless edits are pending.
    function externalChange() {
        if (!store.dirty)
            store.load();
        else
            store.notify(qsTr("The configuration changed on disk. Apply keeps your changes; Reset loads the files."), "warning");
    }

    function value(scope: string, path: string): var {
        return scope === "token" ? store.tokenValues.flat[path] : Model.settingValue(store.settings, path);
    }

    function isDefault(scope: string, path: string): bool {
        return scope === "token" ? Model.isTokenDefault(store.state, store.tokenValues, path)
                                 : Model.isSettingDefault(store.state, path);
    }

    function set(scope: string, path: string, v: var) {
        const next = scope === "token" ? Model.setToken(store.state, path, v) : Model.setSetting(store.state, path, v);
        if (next.lastError !== "")
            store.notify(next.lastError, "error");
        store.state = next;
    }

    function selectPreset(id: string) {
        store.state = Model.selectPreset(store.state, id);
    }

    function defaults(page: string) {
        const p = Fields.pagePaths(page);
        store.state = Model.resetTokens(Model.resetSettings(store.state, p.settings), p.tokens);
    }

    function revert() {
        store.state = Model.revert(store.state);
        store.message = null;
    }

    // Writes presets first (the settings may refer to a new one), then settings.json, then the
    // start-up files whose switch changed.
    function runPlan(plan: var): bool {
        for (const w of plan.writes) {
            const e = store.backend.writePreset(w.file, w.text);
            if (e !== "") {
                store.notify(qsTr("Could not save the preset %1: %2").arg(w.id).arg(e), "error");
                return false;
            }
        }
        for (const f of plan.removes) {
            const e = store.backend.removePreset(f);
            if (e !== "") {
                store.notify(qsTr("Could not remove %1: %2").arg(f).arg(e), "error");
                return false;
            }
        }
        if (plan.settingsText !== null) {
            const e = store.backend.writeSettings(plan.settingsText);
            if (e !== "") {
                store.notify(qsTr("Could not save the settings: %1").arg(e), "error");
                return false;
            }
        }
        for (const kind of Object.keys(plan.startup)) {
            const e = store.backend.setStartup(kind, plan.startup[kind]);
            if (e !== "")
                store.notify(e, "warning");
        }
        store.state = plan.state;
        return true;
    }

    function apply(): bool {
        const ok = store.runPlan(Model.planSave(store.state));
        if (ok && (!store.message || store.message.type !== "warning"))
            store.message = null;
        return ok;
    }

    function factoryReset(deleteUserPresets: bool) {
        if (store.runPlan(Model.factoryReset(store.state, deleteUserPresets)))
            store.notify(qsTr("Factory settings restored."), "positive");
    }

    // ---- preset files (written at once) --------------------------------------------------------
    function writeNewPreset(r: var): bool {
        const e = store.backend.writePreset(r.file, r.text);
        if (e !== "") {
            store.notify(e, "error");
            return false;
        }
        store.state = Model.presetWritten(store.state, r.id, r.file, r.doc);
        return true;
    }

    function importFrom(url: string) {
        const f = store.backend.readFile(url);
        if (!f.ok) {
            store.notify(qsTr("Could not read the file: %1").arg(f.error), "error");
            return;
        }
        const r = Model.importPreset(store.state, f.text);
        if (!r.ok) {
            store.notify(qsTr("This file is not a valid preset: %1").arg(r.error), "error");
            return;
        }
        if (store.writeNewPreset(r))
            store.notify(r.warnings.length ? qsTr("Imported “%1” with notes: %2").arg(r.doc.name).arg(r.warnings.join("; "))
                                           : qsTr("Imported “%1”.").arg(r.doc.name),
                         r.warnings.length ? "warning" : "positive");
    }

    function exportTo(id: string, url: string, withOverrides: bool) {
        const r = Model.exportPreset(store.state, id, withOverrides);
        const e = r.ok ? store.backend.writeFile(url, r.text) : r.error;
        store.notify(e === "" ? qsTr("Exported “%1”.").arg(Model.presetName(store.state, id))
                              : qsTr("Could not export: %1").arg(e), e === "" ? "positive" : "error");
    }

    function duplicate(id: string) {
        const r = Model.duplicatePreset(store.state, id);
        if (r.ok && store.writeNewPreset(r))
            store.notify(qsTr("Created “%1”.").arg(r.doc.name), "positive");
    }

    function rename(id: string, name: string) {
        const r = Model.renamePreset(store.state, id, name);
        if (!r.ok) {
            store.notify(r.error, "error");
        } else if (!r.doc) {
            store.state = Model.presetRenamedPending(store.state, id, r.name);
        } else {
            const e = store.backend.writePreset(r.file, r.text);
            if (e !== "")
                store.notify(e, "error");
            else
                store.state = Model.presetWritten(store.state, id, r.file, r.doc);
        }
    }

    function remove(id: string) {
        const c = Model.canDeletePreset(store.state, id);
        if (!c.ok)
            return;
        const file = store.state.savedUser[id] ? store.state.savedUser[id].file : "";
        const e = file !== "" ? store.backend.removePreset(file) : "";
        if (e !== "")
            store.notify(e, "error");
        else
            store.state = Model.presetRemoved(store.state, id);
    }

    function canDelete(id: string): var {
        return Model.canDeletePreset(store.state, id);
    }

    function clearOverrides() {
        store.state = Model.clearOverrides(store.state);
    }

    readonly property Connections backendLink: Connections {
        target: store.backend
        function onConfigChanged() {
            store.externalChange();
        }
    }
}
