// SPDX-License-Identifier: GPL-3.0-or-later
// About and diagnostics: version, what the running island supports and what is
// missing, and problems found in the configuration files.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtCore
import org.kde.kirigami as Kirigami

Kirigami.ScrollablePage {
    id: page

    required property var store
    readonly property var backend: page.store.backend
    readonly property var features: page.backend ? page.backend.hostFeatures : []
    // What the island's sources reported; problems of the files are listed from the files below.
    readonly property var reports: (page.backend && page.backend.hostRunning ? page.backend.hostReports || [] : [])
        .filter(r => String(r).indexOf("settings: ") !== 0)
    readonly property var problems: {
        const out = [];
        const st = page.store.state;
        if (st.settingsError !== "")
            out.push(qsTr("settings.json: %1").arg(st.settingsError));
        for (const w of page.store.effective.warnings)
            out.push(qsTr("settings.json: %1").arg(w));
        for (const e of st.presetErrors)
            out.push(qsTr("presets/%1: %2").arg(e.file).arg(e.error));
        for (const id of Object.keys(st.presetWarnings))
            out.push(qsTr("preset %1: %2").arg(id).arg(st.presetWarnings[id].join("; ")));
        return out;
    }

    title: qsTr("About")

    // The home directory as "~" (screenshots and bug reports carry no user names).
    function home(path: string): string {
        const h = StandardPaths.writableLocation(StandardPaths.HomeLocation).toString().replace(/^file:\/\//, "");
        return h !== "" && path.indexOf(h + "/") === 0 ? "~" + path.substring(h.length) : path;
    }

    Kirigami.FormLayout {
        QQC2.Label { Kirigami.FormData.label: qsTr("Eyot:"); text: page.backend ? page.backend.version : "" }
        QQC2.Label { Kirigami.FormData.label: qsTr("Configuration:"); text: page.backend ? page.home(page.backend.configDir) : "" }
        RowLayout {
            Kirigami.FormData.label: qsTr("Island:")
            QQC2.Label { text: page.backend && page.backend.hostRunning ? qsTr("running") : qsTr("not running") }
            QQC2.Button {
                icon.name: "view-refresh"
                text: qsTr("Check")
                onClicked: page.backend.refreshHost()
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Features")
        }
        Repeater {
            model: [{ id: "blur", text: qsTr("Background blur"), why: qsTr("needs the blur effect of KWin") },
                    { id: "pipewire", text: qsTr("Microphone and camera detection"), why: qsTr("built without PipeWire") },
                    { id: "pulseaudio", text: qsTr("Volume pop-ups in replace mode"), why: qsTr("built without PulseAudioQt") },
                    { id: "kconfig", text: qsTr("Plasma's colours and pop-up switch"), why: qsTr("built without KConfig") },
                    { id: "canberra", text: qsTr("Timer sound"), why: qsTr("built without libcanberra") }]
            delegate: QQC2.Label {
                required property var modelData
                Kirigami.FormData.label: modelData.text + ":"
                text: !page.backend || !page.backend.hostRunning ? qsTr("unknown (the island is not running)")
                      : page.features.indexOf(modelData.id) >= 0 ? qsTr("available") : qsTr("missing — %1").arg(modelData.why)
            }
        }
        QQC2.Label {
            Kirigami.FormData.label: qsTr("Real spectrum:")
            text: page.backend && page.backend.spectrumToolFound ? qsTr("available") : qsTr("missing — install cava")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Problems")
        }
        QQC2.Label {
            Kirigami.FormData.label: qsTr("Island:")
            Layout.maximumWidth: Kirigami.Units.gridUnit * 28
            wrapMode: Text.Wrap
            text: !page.backend || !page.backend.hostRunning ? qsTr("unknown (the island is not running)")
                  : page.reports.length ? page.reports.join("\n") : qsTr("none")
        }
        QQC2.Label {
            Kirigami.FormData.label: qsTr("Files:")
            Layout.maximumWidth: Kirigami.Units.gridUnit * 28
            wrapMode: Text.Wrap
            text: page.problems.length ? page.problems.join("\n") : qsTr("none")
        }
    }
}
