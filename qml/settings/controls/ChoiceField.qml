// SPDX-License-Identifier: GPL-3.0-or-later
// One of several values as a combo box. options: [{value, text}]; a value not in the list is
// shown as it is.
import QtQuick
import QtQuick.Controls as QQC2

QQC2.ComboBox {
    id: field

    required property var store
    required property string path
    property string scope: "settings"
    property var options: []
    readonly property var current: field.store.value(field.scope, field.path)

    model: field.options
    textRole: "text"
    valueRole: "value"
    currentIndex: field.options.findIndex(o => JSON.stringify(o.value) === JSON.stringify(field.current))
    displayText: field.currentIndex >= 0 ? field.currentText : String(field.current)
    onActivated: index => field.store.set(field.scope, field.path, field.options[index].value)
}
