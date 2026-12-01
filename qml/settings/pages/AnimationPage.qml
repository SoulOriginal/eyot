// SPDX-License-Identifier: GPL-3.0-or-later
// Animation: the style, Plasma's speed, overshoot, spring profiles and their roles,
// and the details of the dissolve and of the viscous split.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../controls"
import "../preview"
import "../settingsmodel.mjs" as Model

Kirigami.ScrollablePage {
    id: page

    required property var store
    readonly property var springs: page.store.value("token", "motion.springs") || ({})
    readonly property var profileOptions: Object.keys(page.springs).map(n => ({ value: n, text: ({
        smooth: qsTr("Smooth"), bouncy: qsTr("Bouncy"), snappy: qsTr("Snappy") })[n] || n }))

    title: qsTr("Animation")

    ColumnLayout {
        spacing: Kirigami.Units.largeSpacing

        PreviewPane {
            Layout.fillWidth: true
            store: page.store
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            ChoiceField {
                store: page.store; path: "appearance.animationStyle"
                Kirigami.FormData.label: qsTr("Style:")
                options: [{ value: "off", text: qsTr("Off — changes are instant") },
                          { value: "simple", text: qsTr("Simple — slide and cross-fade") },
                          { value: "smooth", text: qsTr("Smooth — springs without bounce") },
                          { value: "expressive", text: qsTr("Expressive — bounce, blur and viscous split") }]
            }
            CheckField { store: page.store; path: "motion.enabled"; Kirigami.FormData.label: qsTr("Motion:"); text: qsTr("Animate changes") }
            CheckField { store: page.store; path: "motion.reduce"; text: qsTr("Reduce motion (instant changes)") }
            CheckField { store: page.store; path: "motion.overshoot"; text: qsTr("Let shapes overshoot a little") }
            CheckField {
                store: page.store; path: "motion.followPlasmaSpeed"
                text: qsTr("Follow Plasma's animation speed (now ×%1)").arg(page.store.backend ? Number(page.store.backend.plasmaAnimationFactor).toFixed(2) : "1")
            }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Spring profiles")
            }
            Repeater {
                model: Object.keys(page.springs)
                delegate: RowLayout {
                    id: row
                    readonly property string path: "motion.springs"
                    required property string modelData
                    Kirigami.FormData.label: (page.profileOptions.find(o => o.value === row.modelData) || { text: row.modelData }).text + ":"
                    QQC2.Label { text: qsTr("duration") }
                    QQC2.SpinBox {
                        from: 5; to: 500; stepSize: 5; editable: true
                        value: Math.round((page.springs[row.modelData] ? page.springs[row.modelData].duration : 0.5) * 100)
                        textFromValue: (v, locale) => Number(v / 100).toLocaleString(locale, "f", 2) + " s"
                        valueFromText: (t, locale) => Math.round(Number.fromLocaleString(locale, t.replace(/\s*s$/, "")) * 100)
                        onValueModified: page.store.set("token", "motion.springs", Model.withSpring(page.springs, row.modelData, "duration", value / 100))
                    }
                    QQC2.Label { text: qsTr("bounce") }
                    QQC2.SpinBox {
                        from: 0; to: 95; stepSize: 5; editable: true
                        value: Math.round((page.springs[row.modelData] ? page.springs[row.modelData].bounce : 0) * 100)
                        textFromValue: (v, locale) => Number(v / 100).toLocaleString(locale, "f", 2)
                        valueFromText: (t, locale) => Math.round(Number.fromLocaleString(locale, t) * 100)
                        onValueModified: page.store.set("token", "motion.springs", Model.withSpring(page.springs, row.modelData, "bounce", value / 100))
                    }
                }
            }
            ChoiceField { store: page.store; scope: "token"; path: "motion.grow"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Growing:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.shrink"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Shrinking:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.content"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Content change:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.hudInOut"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Pop-ups in and out:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.hudValue"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Pop-up value:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.hover"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Hover and press:") }
            ChoiceField { store: page.store; scope: "token"; path: "motion.split"; options: page.profileOptions; Kirigami.FormData.label: qsTr("Split and merge:") }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: qsTr("Details")
            }
            NumberField { store: page.store; scope: "token"; path: "motion.contentBlur"; Kirigami.FormData.label: qsTr("Dissolve blur:") }
            NumberField { store: page.store; scope: "token"; path: "motion.contentScale"; Kirigami.FormData.label: qsTr("Dissolve scale:") }
            NumberField { store: page.store; scope: "token"; path: "motion.contentDelay"; unit: "s"; Kirigami.FormData.label: qsTr("Incoming content delay:") }
            NumberField { store: page.store; scope: "token"; path: "motion.contentOutTimeScale"; Kirigami.FormData.label: qsTr("Outgoing content speed:") }
            NumberField { store: page.store; scope: "token"; path: "motion.hoverGrow"; realStep: 0.005; Kirigami.FormData.label: qsTr("Hover growth:") }
            NumberField { store: page.store; scope: "token"; path: "motion.pressScale"; Kirigami.FormData.label: qsTr("Press scale:") }
            NumberField { store: page.store; scope: "token"; path: "motion.gooRadius"; Kirigami.FormData.label: qsTr("Viscous radius:") }
            NumberField { store: page.store; scope: "token"; path: "motion.neckMinDuration"; unit: "s"; Kirigami.FormData.label: qsTr("Shortest neck:") }
            NumberField { store: page.store; scope: "token"; path: "motion.stretchMax"; Kirigami.FormData.label: qsTr("Circle stretch:") }
        }
    }
}
