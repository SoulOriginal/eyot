// SPDX-License-Identifier: GPL-3.0-or-later
//
// The settings pages (qml/settings/pages) with a fake backend: every page loads, every settings
// key and token of the schema has a control on its page (fields.mjs), the field table
// matches schema.mjs's ranges, and edits made through the controls reach the store and Apply.

import QtQuick
import QtTest

import "../../qml/settings"
import "../../qml/settings/fields.mjs" as Fields
import "../../qml/logic/schema.mjs" as S
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "SettingsPages"
    when: windowShown
    width: 1000
    height: 800

    QtObject {
        id: fake
        property var plasmaTheme: ({ colors: { Header: { BackgroundNormal: "#202326", ForegroundNormal: "#fcfcfc" } },
                                     accentColor: "#3daee9", font: { family: "Sans" } })
        property real plasmaAnimationFactor: 1
        property bool hostRunning: true
        property var hostFeatures: ["blur"]
        property var hostReports: ["osd: replace mode is paused", "settings: unknown setting x"]
        property bool spectrumToolFound: false
        property string version: "0.0.0"
        property string configDir: "/tmp/eyot-test"
        property var written: ({})
        property var presetFiles: []
        signal configChanged()
        function readAll() {
            return { settingsText: null, builtinTexts: [], presetFiles: fake.presetFiles };
        }
        function writeSettings(text) { fake.written["settings.json"] = text; return ""; }
        function writePreset(file, text) { fake.written[file] = text; return ""; }
        function removePreset(file) { fake.written[file] = null; return ""; }
        function readFile(url) { return { ok: false, error: "none" }; }
        function writeFile(url, text) { return ""; }
        function startupState() { return { autostart: true, dbusActivation: true, autostartSystem: false, dbusSystem: false }; }
        function setStartup(kind, enabled) { fake.written["startup." + kind] = enabled; return ""; }
        function refreshHost() {}
    }

    Store {
        id: store
        backend: fake
    }

    function collect(item, out) {
        if (!item)
            return;
        if (typeof item.path === "string" && item.path !== "")
            out[item.path] = item;
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++)
            collect(kids[i], out);
        if (item.contentItem && item.contentItem !== item)
            collect(item.contentItem, out);
    }

    function openPage(file) {
        const c = Qt.createComponent("../../qml/settings/pages/" + file);
        compare(c.status, Component.Ready, c.errorString());
        const p = createTemporaryObject(c, tc, { store: store, width: 900, height: 700 });
        verify(p !== null);
        return p;
    }

    function init() {
        fake.written = {};
        store.load();
    }

    function test_pages_cover_every_key_data() {
        return [
            { tag: "appearance", file: "AppearancePage.qml" },
            { tag: "content", file: "ContentPage.qml" },
            { tag: "sources", file: "SourcesPage.qml" },
            { tag: "animation", file: "AnimationPage.qml" },
            { tag: "behaviour", file: "BehaviourPage.qml" }
        ];
    }

    function test_pages_cover_every_key(data) {
        const p = openPage(data.file);
        const found = {};
        collect(p, found);
        const want = Fields.pagePaths(data.tag);
        const missing = want.settings.concat(want.tokens).filter(k => !found[k]);
        compare(missing.join(", "), "");
    }

    function test_other_pages_load() {
        verify(openPage("PresetsPage.qml"));
        verify(openPage("AboutPage.qml"));
    }

    // Replace mode of the OSD is offered only with PulseAudioQt and KConfig in the running host;
    // the host's reports reach the OSD section and Diagnostics.
    function test_osd_replace_and_reports() {
        const p = openPage("SourcesPage.qml");
        compare(p.replaceAvailable, false);
        compare(JSON.stringify(p.osdReports), JSON.stringify(["replace mode is paused"]));
        fake.hostFeatures = ["blur", "pulseaudio", "kconfig"];
        compare(p.replaceAvailable, true);
        fake.hostFeatures = ["blur", "pulseaudio"];
        compare(p.replaceAvailable, false);
        fake.hostFeatures = ["blur"];
        const a = openPage("AboutPage.qml");
        compare(JSON.stringify(a.reports), JSON.stringify(["osd: replace mode is paused"]));
        fake.hostRunning = false;
        compare(a.reports.length, 0);
        compare(p.osdReports.length, 0);
        fake.hostRunning = true;
    }

    // sources.<id>.timeout: "Hide after" for sources with activities, the pop-up duration
    // (0.5–10 s) for sources that only show pop-ups, nothing for notifications (own duration).
    function test_source_timeout_controls() {
        const p = openPage("SourcesPage.qml");
        const found = {};
        collect(p, found);
        const checkBoxOf = f => f.parent.children[0];
        for (let i = 0; i < Fields.SOURCES.length; i++) {
            const src = Fields.SOURCES[i];
            const f = found["sources." + src.id + ".timeout"];
            verify(["activity", "flash", "none"].indexOf(src.timeout) >= 0, src.id);
            if (src.timeout === "none") {
                verify(!f || f.parent.parent.timeoutKind === "none", src.id);
                continue;
            }
            verify(!!f, src.id);
            compare(f.parent.parent.timeoutKind, src.timeout, src.id);
            if (src.timeout === "flash") {
                compare(f.to, 10, src.id);
                compare(f.from, 0.5, src.id);
                compare(checkBoxOf(f).text, "Pop-ups stay", src.id);
            } else {
                compare(f.to, Fields.SOURCE_TIMEOUT.max, src.id);
                compare(checkBoxOf(f).text, "Hide after", src.id);
            }
        }
        for (const id of ["osd", "dnd", "bluetooth", "audioOutput", "display", "nightlight"])
            compare(Fields.sourceTimeoutKind(id), "flash", id);
        compare(Fields.sourceTimeoutKind("notifications"), "none");
        compare(Fields.sourceTimeoutKind("unknown"), "none");
        // turning the pop-up duration on starts at the default flash duration
        const cb = checkBoxOf(found["sources.bluetooth.timeout"]);
        cb.toggle();
        cb.toggled();
        compare(store.value("settings", "sources.bluetooth.timeout"), 2.5);
        cb.toggle();
        cb.toggled();
        compare(store.value("settings", "sources.bluetooth.timeout"), null);
    }

    function test_every_key_has_a_page() {
        const pages = Fields.PAGES;
        for (const k of Fields.settingsPaths()) {
            const f = Fields.settingField(k);
            verify(f !== null, "no field for " + k);
            verify(pages.indexOf(f.page) >= 0, k);
        }
        for (const t of T.tokenNames()) {
            const f = Fields.tokenField(t);
            verify(f !== null && pages.indexOf(f.page) >= 0, t);
        }
    }

    function test_ranges_match_schema() {
        for (const k of Object.keys(Fields.SETTINGS)) {
            const f = Fields.SETTINGS[k];
            if (f.kind !== "int" && f.kind !== "real" && f.kind !== "thickness")
                continue;
            const ok = v => {
                const doc = { schemaVersion: 1 };
                let o = doc;
                const parts = k.split(".");
                for (let i = 0; i < parts.length - 1; i++)
                    o = o[parts[i]] = {};
                o[parts[parts.length - 1]] = v;
                return S.validateSettings(doc).warnings.length === 0;
            };
            verify(ok(f.min), k + " min");
            verify(ok(f.max), k + " max");
            verify(!ok(f.max + 1), k + " above max");
            verify(!ok(f.min - 1), k + " below min");
        }
    }

    function test_controls_edit_and_apply() {
        const p = openPage("BehaviourPage.qml");
        const found = {};
        collect(p, found);
        const hover = found["mouse.hoverExpands"];
        verify(hover.checked);
        hover.toggle();
        hover.toggled();
        compare(store.settings.mouse.hoverExpands, false);
        verify(store.dirty);
        verify(store.apply());
        compare(JSON.parse(fake.written["settings.json"]).mouse.hoverExpands, false);
        verify(!store.dirty);
    }

    function test_token_edit_creates_copy_on_apply() {
        const p = openPage("AppearancePage.qml");
        const found = {};
        collect(p, found);
        found["blur.enabled"].toggle();
        found["blur.enabled"].toggled();
        compare(store.activePreset, "three-part-custom");
        compare(store.previewTokens.blur.enabled, true);
        verify(store.apply());
        verify(fake.written["three-part-custom.json"].indexOf("\"blur\"") > 0);
        compare(JSON.parse(fake.written["settings.json"]).preset, "three-part-custom");
    }

    function test_startup_switch_syncs_files() {
        store.set("settings", "startup.autostart", false);
        verify(store.apply());
        compare(fake.written["startup.autostart"], false);
        compare(fake.written["startup.dbusActivation"], undefined);
    }
}
