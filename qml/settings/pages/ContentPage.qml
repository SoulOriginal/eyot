// SPDX-License-Identifier: GPL-3.0-or-later
// Content: what the island shows when nothing happens,
// what each part of the capsule holds, and the text of an activity.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../controls"
import "../preview"
import "../../logic/tokens.mjs" as Tokens

Kirigami.ScrollablePage {
    id: page

    required property var store
    // Part contents from the token table (new kinds of content appear here by themselves).
    readonly property var partValues: Tokens.tokenType("threePart.left").split(":")[1].split("|")
    readonly property var partLabels: ({ date: qsTr("Date"), time: qsTr("Time"), status: qsTr("Status icons"), none: qsTr("Nothing") })
    readonly property var partOptions: partValues.map(v => ({ value: v, text: partLabels[v] || v }))
    readonly property var statusValues: Tokens.tokenType("threePart.statusItems").split(":")[1].split("|")
    readonly property var statusLabels: ({ privacy: qsTr("Microphone, camera and screen dots"), dnd: qsTr("Do Not Disturb"),
                                           battery: qsTr("Battery (on battery, low or charging)"),
                                           layout: qsTr("Keyboard layout (with more than one)") })

    title: qsTr("Content")

    ColumnLayout {
        spacing: Kirigami.Units.largeSpacing

        PreviewPane {
            Layout.fillWidth: true
            store: page.store
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            ChoiceField {
                store: page.store; scope: "token"; path: "idle.mode"
                Kirigami.FormData.label: qsTr("When nothing happens:")
                options: Tokens.tokenType("idle.mode").split(":")[1].split("|").map(v => ({ value: v, text: ({
                    hidden: qsTr("Hide the island"), pill: qsTr("Show an empty pill"), clock: qsTr("Show the time"),
                    threePart: qsTr("Show three parts") })[v] || v }))
            }
            CheckField { store: page.store; scope: "token"; path: "idle.card"; text: qsTr("A click opens a card with the date and a timer") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Three parts")
            }
            ChoiceField { store: page.store; scope: "token"; path: "threePart.left"; options: page.partOptions; Kirigami.FormData.label: qsTr("Left:") }
            ChoiceField { store: page.store; scope: "token"; path: "threePart.center"; options: page.partOptions; Kirigami.FormData.label: qsTr("Centre:") }
            ChoiceField { store: page.store; scope: "token"; path: "threePart.right"; options: page.partOptions; Kirigami.FormData.label: qsTr("Right:") }
            CheckField { store: page.store; scope: "token"; path: "threePart.mirrorWidths"; text: qsTr("Keep the centre exactly in the middle") }
            ChoiceField {
                store: page.store; scope: "token"; path: "threePart.align"
                enabled: page.store.value("token", "threePart.mirrorWidths") !== true
                Kirigami.FormData.label: qsTr("Uneven sides:")
                options: [{ value: "shape", text: qsTr("Centre the whole capsule") },
                          { value: "center", text: qsTr("Keep the centre part in the middle") }]
            }
            ColumnLayout {
                readonly property string path: "threePart.statusItems"
                Kirigami.FormData.label: qsTr("Status icons:")
                Repeater {
                    model: page.statusValues
                    delegate: QQC2.CheckBox {
                        required property string modelData
                        readonly property var items: page.store.value("token", "threePart.statusItems") || []
                        text: page.statusLabels[modelData] || modelData
                        checked: items.indexOf(modelData) >= 0
                        onToggled: page.store.set("token", "threePart.statusItems",
                                                  checked ? items.concat([modelData]) : items.filter(x => x !== modelData))
                    }
                }
            }
            TextValueField {
                store: page.store; scope: "token"; path: "threePart.dateFormat"
                Kirigami.FormData.label: qsTr("Date format:")
                parse: t => ({ ok: t.length > 0 && t.length <= 64, value: t })
                QQC2.ToolTip.text: qsTr("Example: %1").arg(Qt.locale().toString(new Date(), text))
                QQC2.ToolTip.visible: hovered || activeFocus
            }
            TextValueField {
                store: page.store; scope: "token"; path: "threePart.timeFormat"
                Kirigami.FormData.label: qsTr("Time format:")
                parse: t => ({ ok: t.length > 0 && t.length <= 64, value: t })
                QQC2.ToolTip.text: qsTr("Example: %1").arg(Qt.locale().toString(new Date(), text))
                QQC2.ToolTip.visible: hovered || activeFocus
            }
            TextValueField {
                store: page.store; scope: "token"; path: "threePart.locale"
                Kirigami.FormData.label: qsTr("Language of date and time:")
                placeholderText: qsTr("System")
                parse: t => ({ ok: t === "" || /^[A-Za-z]{2,3}([_-][A-Za-z0-9]{2,8}){0,2}(\.[A-Za-z0-9-]{1,16})?$/.test(t), value: t })
                QQC2.ToolTip.text: qsTr("A locale name such as de_DE or ru_RU; empty: the system's")
                QQC2.ToolTip.visible: hovered || activeFocus
            }
            NumberField { store: page.store; scope: "token"; path: "threePart.dateSize"; Kirigami.FormData.label: qsTr("Date size:") }
            NumberField { store: page.store; scope: "token"; path: "threePart.dateOpacity"; realStep: 0.05; unit: ""; Kirigami.FormData.label: qsTr("Date opacity:") }
            NumberField { store: page.store; scope: "token"; path: "threePart.timeSize"; Kirigami.FormData.label: qsTr("Time size:") }
            NumberField { store: page.store; scope: "token"; path: "threePart.timeWeight"; realStep: 100; Kirigami.FormData.label: qsTr("Time weight:") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Activities")
            }
            ChoiceField {
                store: page.store; scope: "token"; path: "compact.center"
                Kirigami.FormData.label: qsTr("Between the two halves:")
                options: [{ value: "none", text: qsTr("Nothing") }, { value: "gap", text: qsTr("An empty gap") },
                          { value: "clock", text: qsTr("The time") }]
            }
            NumberField { store: page.store; scope: "token"; path: "compact.centerGap"; Kirigami.FormData.label: qsTr("Gap width:") }
            CheckField { store: page.store; scope: "token"; path: "compact.showTitle"; Kirigami.FormData.label: qsTr("Text:"); text: qsTr("Show the title") }
            CheckField { store: page.store; scope: "token"; path: "compact.showSubtitle"; text: qsTr("Show the subtitle when it fits") }
        }
    }
}
