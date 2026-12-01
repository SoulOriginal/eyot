// SPDX-License-Identifier: GPL-3.0-or-later
// A text value (formats, lists written as text). `parse(text)` returns {ok, value}; invalid text
// is marked and not stored. `format(value)` turns the stored value into text.
import QtQuick
import QtQuick.Controls as QQC2

QQC2.TextField {
    id: field

    required property var store
    required property string path
    property string scope: "settings"
    property var parse: t => ({ ok: true, value: t })
    property var format: v => v === undefined || v === null ? "" : String(v)
    readonly property bool valid: field.parse(field.text).ok

    text: field.format(field.store.value(field.scope, field.path))
    color: field.valid ? palette.text : "#da4453"
    onEditingFinished: {
        const r = field.parse(field.text);
        if (r.ok)
            field.store.set(field.scope, field.path, r.value);
    }
}
