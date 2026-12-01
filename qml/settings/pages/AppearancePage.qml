// SPDX-License-Identifier: GPL-3.0-or-later
// Appearance: the preset, colours, edge, blur and shadow, shape and sizes, fonts.
// Editing a built-in preset keeps the changes in a user copy.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../controls"
import "../preview"
import "../../logic/tokens.mjs" as Tokens
import "../../host/config.mjs" as Config

Kirigami.ScrollablePage {
    id: page

    required property var store
    readonly property var resolved: Tokens.resolveAuto(page.store.tokenValues.flat,
                                                       Config.scheme(page.store.backend ? page.store.backend.plasmaTheme : null)).flat

    title: qsTr("Appearance")

    ColumnLayout {
        spacing: Kirigami.Units.largeSpacing

        PreviewPane {
            Layout.fillWidth: true
            store: page.store
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: page.store.tokenValues.overridden.length > 0
            type: Kirigami.MessageType.Information
            text: qsTr("settings.json overrides %n token(s) on top of the preset.", "", page.store.tokenValues.overridden.length)
            actions: Kirigami.Action {
                text: qsTr("Remove overrides")
                onTriggered: page.store.clearOverrides()
            }
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.ComboBox {
                id: presetBox
                readonly property string path: "preset"
                Kirigami.FormData.label: qsTr("Preset:")
                model: page.store.presets
                textRole: "name"
                valueRole: "id"
                currentIndex: page.store.presets.findIndex(p => p.id === page.store.activePreset)
                onActivated: index => page.store.selectPreset(page.store.presets[index].id)
            }
            QQC2.Label {
                Layout.maximumWidth: Kirigami.Units.gridUnit * 26
                wrapMode: Text.Wrap
                opacity: 0.7
                text: {
                    const p = page.store.presets.find(x => x.id === page.store.activePreset);
                    if (!p)
                        return "";
                    if (!p.builtin && p["extends"])
                        return qsTr("Your preset, based on “%1”.").arg(page.store.presets.find(x => x.id === p["extends"])
                                                                        ? page.store.presets.find(x => x.id === p["extends"]).name : p["extends"]);
                    return p.description + (p.builtin ? " " + qsTr("Changes are saved as your own copy.") : "");
                }
            }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Colours")
            }
            ColorField { store: page.store; path: "color.background"; shown: page.resolved["color.background"]; Kirigami.FormData.label: qsTr("Background:") }
            ColorField { store: page.store; path: "color.foreground"; shown: page.resolved["color.foreground"]; Kirigami.FormData.label: qsTr("Text:") }
            ColorField { store: page.store; path: "color.foregroundDim"; shown: page.resolved["color.foregroundDim"]; Kirigami.FormData.label: qsTr("Secondary text:") }
            ColorField { store: page.store; path: "color.accent"; shown: page.resolved["color.accent"]; Kirigami.FormData.label: qsTr("Accent:") }
            ColorField { store: page.store; path: "color.positive"; shown: page.resolved["color.positive"]; Kirigami.FormData.label: qsTr("Success:") }
            ColorField { store: page.store; path: "color.negative"; shown: page.resolved["color.negative"]; Kirigami.FormData.label: qsTr("Error:") }
            ColorField { store: page.store; path: "color.warning"; shown: page.resolved["color.warning"]; Kirigami.FormData.label: qsTr("Warning:") }
            ColorField { store: page.store; path: "color.micDot"; special: ""; shown: page.resolved["color.micDot"]; Kirigami.FormData.label: qsTr("Microphone dot:") }
            ColorField { store: page.store; path: "color.cameraDot"; special: ""; shown: page.resolved["color.cameraDot"]; Kirigami.FormData.label: qsTr("Camera dot:") }
            ColorField { store: page.store; path: "color.screenDot"; special: ""; shown: page.resolved["color.screenDot"]; Kirigami.FormData.label: qsTr("Screen sharing dot:") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Edge, blur and shadow")
            }
            NumberField { store: page.store; scope: "token"; path: "edge.width"; Kirigami.FormData.label: qsTr("Edge width:") }
            ColorField { store: page.store; path: "edge.color"; shown: page.resolved["edge.color"]; Kirigami.FormData.label: qsTr("Edge colour:") }
            QQC2.CheckBox {
                readonly property string path: "edge.gradient"
                Kirigami.FormData.label: qsTr("Gradient edge:")
                text: qsTr("Light falling from the top left")
                checked: page.store.value("token", "edge.gradient") !== null
                onToggled: page.store.set("token", "edge.gradient", checked
                                          ? (Tokens.builtinFlat("glass")["edge.gradient"]) : null)
            }
            ChoiceField {
                store: page.store; scope: "token"; path: "edge.keyline"
                Kirigami.FormData.label: qsTr("Activity colour:")
                options: [{ value: "activity", text: qsTr("Tint the edge with the activity's accent") }, { value: "none", text: qsTr("Plain edge") }]
            }
            ColorField { store: page.store; path: "edge.highlightTop"; special: "none"; shown: page.resolved["edge.highlightTop"] || "transparent"; Kirigami.FormData.label: qsTr("Top highlight:") }
            CheckField {
                store: page.store; scope: "token"; path: "blur.enabled"
                Kirigami.FormData.label: qsTr("Blur:")
                text: qsTr("Blur what is behind the island")
            }
            ColorField {
                store: page.store; path: "color.blurFallback"; shown: page.resolved["color.blurFallback"]
                Kirigami.FormData.label: qsTr("Without blur:")
                specialText: qsTr("Denser theme background")
            }
            ColorField { store: page.store; path: "shadow.color"; special: "none"; shown: page.resolved["shadow.color"] || "transparent"; Kirigami.FormData.label: qsTr("Shadow:") }
            NumberField { store: page.store; scope: "token"; path: "shadow.blur"; Kirigami.FormData.label: qsTr("Shadow softness:") }
            NumberField { store: page.store; scope: "token"; path: "shadow.offsetY"; Kirigami.FormData.label: qsTr("Shadow offset:") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Shape and size")
            }
            NumberField { store: page.store; scope: "token"; path: "shape.height"; Kirigami.FormData.label: qsTr("Height:") }
            RowLayout {
                readonly property string path: "shape.radius"
                Kirigami.FormData.label: qsTr("Corner radius:")
                QQC2.CheckBox {
                    id: pill
                    text: qsTr("Round ends")
                    checked: page.store.value("token", "shape.radius") === "pill"
                    onToggled: page.store.set("token", "shape.radius", checked ? "pill" : Math.round((page.store.value("token", "shape.height") || 34) / 2))
                }
                QQC2.SpinBox {
                    visible: !pill.checked
                    from: 0
                    to: 400
                    editable: true
                    value: typeof page.store.value("token", "shape.radius") === "number" ? page.store.value("token", "shape.radius") : 0
                    onValueModified: page.store.set("token", "shape.radius", value)
                }
            }
            NumberField { store: page.store; scope: "token"; path: "shape.topMargin"; Kirigami.FormData.label: qsTr("Distance from the top:") }
            CheckField { store: page.store; scope: "token"; path: "shape.attached"; text: qsTr("Attached to the screen edge (square top corners)") }
            NumberField { store: page.store; scope: "token"; path: "shape.paddingX"; Kirigami.FormData.label: qsTr("Side padding:") }
            NumberField { store: page.store; scope: "token"; path: "shape.partGap"; Kirigami.FormData.label: qsTr("Gap between parts:") }
            NumberField { store: page.store; scope: "token"; path: "shape.contentInset"; Kirigami.FormData.label: qsTr("Icon inset:") }
            NumberField { store: page.store; scope: "token"; path: "idle.pillWidth"; Kirigami.FormData.label: qsTr("Empty pill width:") }
            NumberField { store: page.store; scope: "token"; path: "compact.partMinWidth"; Kirigami.FormData.label: qsTr("Activity part width:") }
            NumberField { store: page.store; scope: "token"; path: "compact.maxWidth"; Kirigami.FormData.label: qsTr("Widest activity:") }
            NumberField { store: page.store; scope: "token"; path: "compact.widthStep"; Kirigami.FormData.label: qsTr("Width steps:") }
            NumberField { store: page.store; scope: "token"; path: "minimal.size"; Kirigami.FormData.label: qsTr("Circle size:") }
            NumberField { store: page.store; scope: "token"; path: "minimal.maxWidth"; Kirigami.FormData.label: qsTr("Widest circle:") }
            NumberField { store: page.store; scope: "token"; path: "minimal.gap"; Kirigami.FormData.label: qsTr("Circle gap:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.width"; Kirigami.FormData.label: qsTr("Card width:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.minHeight"; Kirigami.FormData.label: qsTr("Card height, least:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.maxHeight"; Kirigami.FormData.label: qsTr("Card height, most:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.radius"; Kirigami.FormData.label: qsTr("Card corner radius:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.paddingX"; Kirigami.FormData.label: qsTr("Card side padding:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.paddingY"; Kirigami.FormData.label: qsTr("Card top and bottom padding:") }
            NumberField { store: page.store; scope: "token"; path: "expanded.screenMargin"; Kirigami.FormData.label: qsTr("Card distance from screen sides:") }
            NumberField { store: page.store; scope: "token"; path: "hud.width"; Kirigami.FormData.label: qsTr("Pop-up width:") }
            NumberField { store: page.store; scope: "token"; path: "hud.barHeight"; Kirigami.FormData.label: qsTr("Pop-up bar thickness:") }
            NumberField { store: page.store; scope: "token"; path: "ring.width"; Kirigami.FormData.label: qsTr("Ring thickness:") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Fonts")
            }
            QQC2.ComboBox {
                readonly property string path: "font.family"
                Kirigami.FormData.label: qsTr("Font:")
                readonly property var families: [qsTr("Plasma's general font")].concat(Qt.fontFamilies())
                readonly property var current: page.store.value("token", "font.family")
                model: families
                editable: true
                currentIndex: current === "auto" ? 0 : Math.max(0, families.indexOf(current))
                onActivated: index => page.store.set("token", "font.family", index === 0 ? "auto" : families[index])
                onAccepted: page.store.set("token", "font.family", editText === families[0] ? "auto" : editText)
            }
            NumberField { store: page.store; scope: "token"; path: "font.titleSize"; Kirigami.FormData.label: qsTr("Title size:") }
            NumberField { store: page.store; scope: "token"; path: "font.titleWeight"; realStep: 100; Kirigami.FormData.label: qsTr("Title weight:") }
            NumberField { store: page.store; scope: "token"; path: "font.subtitleSize"; Kirigami.FormData.label: qsTr("Subtitle size:") }
            NumberField { store: page.store; scope: "token"; path: "font.bodySize"; Kirigami.FormData.label: qsTr("Card text size:") }
            CheckField { store: page.store; scope: "token"; path: "font.tabularDigits"; text: qsTr("Digits of equal width") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Music")
            }
            NumberField { store: page.store; scope: "token"; path: "media.artRadius"; Kirigami.FormData.label: qsTr("Cover corner radius:") }
            NumberField { store: page.store; scope: "token"; path: "media.expandedArtSize"; Kirigami.FormData.label: qsTr("Cover size in the card:") }
            NumberField { store: page.store; scope: "token"; path: "media.eqBars"; Kirigami.FormData.label: qsTr("Equaliser bars:") }
            NumberField { store: page.store; scope: "token"; path: "media.eqBarWidth"; Kirigami.FormData.label: qsTr("Bar width:") }
            NumberField { store: page.store; scope: "token"; path: "media.eqBarGap"; Kirigami.FormData.label: qsTr("Bar gap:") }
            NumberField { store: page.store; scope: "token"; path: "media.eqMaxHeight"; Kirigami.FormData.label: qsTr("Bar height:") }
        }
    }
}
