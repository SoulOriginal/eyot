// SPDX-License-Identifier: GPL-3.0-or-later
// Behaviour: what may open beside the pill, mouse,
// placement, screens, full-screen windows, privacy and start-up.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../controls"
import "../fields.mjs" as Fields

Kirigami.ScrollablePage {
    id: page

    required property var store
    readonly property var startup: page.store.backend ? page.store.backend.startupState() : ({})
    readonly property var thickness: page.store.value("settings", "placement.panelThickness")
    readonly property bool pillOnly: page.store.value("settings", "presentation.mode") === "pill"

    title: qsTr("Behaviour")

    Kirigami.FormLayout {
        // everything in the pill, or cards and pop-ups beside it
        ChoiceField {
            store: page.store; path: "presentation.mode"
            Kirigami.FormData.label: qsTr("Island:")
            options: [{ value: "full", text: qsTr("Cards and pop-ups beside the pill") },
                      { value: "pill", text: qsTr("Pill only, nothing pops up") }]
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 26
            visible: page.pillOnly
            wrapMode: Text.Wrap
            opacity: 0.7
            text: qsTr("No card opens. Volume and brightness show as a level inside the pill, short messages replace its content for a moment, other activities show as a count. Activities that ask for an answer get their buttons inside the pill; every action is also in the right-click menu.")
        }
        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Mouse")
        }
        CheckField { store: page.store; path: "mouse.hoverExpands"; enabled: !page.pillOnly; Kirigami.FormData.label: qsTr("Hover:"); text: qsTr("Open the card while the pointer rests on the island") }
        NumberField { store: page.store; path: "mouse.hoverDelay"; enabled: !page.pillOnly && page.store.value("settings", "mouse.hoverExpands") === true; Kirigami.FormData.label: qsTr("After:") }
        NumberField { store: page.store; path: "mouse.leaveGrace"; enabled: !page.pillOnly; Kirigami.FormData.label: qsTr("Close after leaving:") }
        CheckField { store: page.store; path: "mouse.clickOpensCard"; enabled: !page.pillOnly; Kirigami.FormData.label: qsTr("Click:"); text: qsTr("A click opens the card (unless the activity has its own action)") }
        QQC2.Label {
            Kirigami.FormData.label: qsTr("Right click:")
            text: qsTr("Menu: dismiss, swap, hide for an hour, settings")
            opacity: 0.7
        }
        ChoiceField {
            store: page.store; path: "mouse.wheel"
            Kirigami.FormData.label: qsTr("Mouse wheel:")
            options: [{ value: "kind", text: qsTr("Volume for music, minutes for timers") },
                      { value: "cycle", text: qsTr("Switch between activities") },
                      { value: "none", text: qsTr("Nothing") }]
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Placement")
        }
        ChoiceField {
            store: page.store; path: "placement.mode"
            Kirigami.FormData.label: qsTr("Position:")
            options: [{ value: "screen-top", text: qsTr("At the top of the screen") },
                      { value: "in-top-panel", text: qsTr("Inside the top panel, in place of the clock") }]
        }
        RowLayout {
            readonly property string path: "placement.panelThickness"
            Kirigami.FormData.label: qsTr("Panel thickness:")
            enabled: page.store.value("settings", "placement.mode") === "in-top-panel"
            QQC2.CheckBox {
                id: autoThickness
                text: qsTr("Detect")
                checked: page.thickness === "auto"
                onToggled: page.store.set("settings", "placement.panelThickness", checked ? "auto" : 32)
            }
            QQC2.SpinBox {
                visible: !autoThickness.checked
                from: Fields.SETTINGS["placement.panelThickness"].min
                to: Fields.SETTINGS["placement.panelThickness"].max
                editable: true
                value: typeof page.thickness === "number" ? page.thickness : 32
                onValueModified: page.store.set("settings", "placement.panelThickness", value)
            }
            QQC2.Label { text: autoThickness.checked ? "" : "px" }
        }
        NumberField {
            store: page.store; path: "placement.panelInset"
            Kirigami.FormData.label: qsTr("Space to the panel's edges:")
            enabled: page.store.value("settings", "placement.mode") === "in-top-panel"
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 26
            visible: page.store.value("settings", "placement.mode") === "in-top-panel"
            wrapMode: Text.Wrap
            opacity: 0.7
            text: qsTr("Remove the panel's clock (or put a spacer there) yourself; Eyot does not change the panel.")
        }
        CheckField {
            store: page.store; path: "placement.followAnchor"
            Kirigami.FormData.label: qsTr("Panel widget:")
            text: qsTr("Sit where the \"Eyot Island\" widget is in a top panel")
        }
        ChoiceField {
            store: page.store; path: "screens.mode"
            Kirigami.FormData.label: qsTr("Screens:")
            options: [{ value: "primary", text: qsTr("Primary screen") }, { value: "all", text: qsTr("Every screen") },
                      { value: "active", text: qsTr("The active screen") }]
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Full-screen windows")
        }
        Flow {
            readonly property string path: "fullscreen.showOver"
            Layout.preferredWidth: Kirigami.Units.gridUnit * 26
            spacing: Kirigami.Units.smallSpacing
            Kirigami.FormData.label: qsTr("Still show:")
            Repeater {
                model: Fields.SETTINGS["fullscreen.showOver"].values
                delegate: QQC2.CheckBox {
                    required property string modelData
                    readonly property var list: page.store.value("settings", "fullscreen.showOver") || []
                    text: ({ critical: qsTr("Critical activities"), call: qsTr("Calls"), timerFinished: qsTr("Finished timers"),
                             hud: qsTr("Volume and brightness pop-ups") })[modelData] || qsTr("Activities of kind “%1”").arg(modelData)
                    checked: list.indexOf(modelData) >= 0
                    onToggled: page.store.set("settings", "fullscreen.showOver",
                                              checked ? list.concat([modelData]) : list.filter(x => x !== modelData))
                }
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Privacy")
        }
        CheckField { store: page.store; path: "privacy.dots"; text: qsTr("Show dots while the microphone, camera or screen is in use") }
        CheckField { store: page.store; path: "privacy.hidePrivateWhileSharing"; text: qsTr("Hide private details while the screen is shared") }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Start-up")
        }
        CheckField {
            store: page.store; path: "startup.autostart"
            text: qsTr("Start the island at login")
            QQC2.ToolTip.text: page.startup.autostart ? qsTr("The autostart entry is installed.") : qsTr("The autostart entry is not installed now.")
            QQC2.ToolTip.visible: hovered
        }
        CheckField {
            store: page.store; path: "startup.dbusActivation"
            enabled: !page.startup.dbusSystem
            text: qsTr("Start the island when a program sends it something")
        }
    }
}
