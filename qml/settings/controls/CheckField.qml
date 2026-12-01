// SPDX-License-Identifier: GPL-3.0-or-later
// A boolean setting or token as a check box.
import QtQuick
import QtQuick.Controls as QQC2

QQC2.CheckBox {
    id: field

    required property var store
    required property string path
    property string scope: "settings"
    // Shown inverted: checked means false (for "hide …" wording of an "enabled" key).
    property bool inverted: false

    checked: (field.store.value(field.scope, field.path) === true) !== field.inverted
    onToggled: field.store.set(field.scope, field.path, field.checked !== field.inverted)
}
