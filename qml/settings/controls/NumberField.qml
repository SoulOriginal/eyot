// SPDX-License-Identifier: GPL-3.0-or-later
// An integer or real setting or token as a spin box with its unit; reals are edited in steps of
// `realStep` (0.01 … 1).
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import "../fields.mjs" as Fields

RowLayout {
    id: field

    required property var store
    required property string path
    property string scope: "settings"
    // Range, step and unit default to the field table (fields.mjs).
    readonly property var desc: field.scope === "token" ? Fields.tokenField(field.path) : Fields.settingField(field.path)
    property real from: field.desc ? field.desc.min : 0
    property real to: field.desc ? field.desc.max : 100
    property real realStep: field.desc && field.desc.step ? field.desc.step : (field.desc && field.desc.kind === "real" ? 0.01 : 1)
    property string unit: field.desc && field.desc.unit ? field.desc.unit : ""
    readonly property bool real: field.realStep < 1
    readonly property real factor: field.real ? Math.round(1 / field.realStep) : 1
    readonly property var current: field.store.value(field.scope, field.path)
    // The units of fields.mjs as shown.
    readonly property var unitNames: ({ ms: qsTr("ms"), s: qsTr("s"), px: qsTr("px"), GiB: qsTr("GiB"),
                                        "%": qsTr("%"), "°C": qsTr("°C") })

    spacing: 6

    QQC2.SpinBox {
        id: spin
        from: Math.round(field.from * field.factor)
        to: Math.round(field.to * field.factor)
        stepSize: field.real ? 1 : Math.max(1, Math.round(field.realStep))
        editable: true
        value: Math.round((typeof field.current === "number" ? field.current : 0) * field.factor)
        textFromValue: (v, locale) => Number(v / field.factor).toLocaleString(locale, "f", field.real ? (field.realStep < 0.01 ? 3 : field.realStep < 0.1 ? 2 : 1) : 0)
        valueFromText: (text, locale) => Math.round(Number.fromLocaleString(locale, text) * field.factor)
        onValueModified: field.store.set(field.scope, field.path, field.real ? spin.value / field.factor : spin.value)
        Accessible.name: field.Accessible.name
    }
    QQC2.Label {
        text: field.unitNames[field.unit] || field.unit
        visible: field.unit !== ""
    }
}
