// SPDX-License-Identifier: GPL-3.0-or-later
//
// Wall-clock text in a Qt date-time format. It only formats `now`; the island view
// owns the single clock timer, armed to the next minute boundary while a clock is shown.
pragma ComponentBehavior: Bound
import QtQuick

Text {
    id: root

    property string format: "hh:mm"
    property double now: 0               // Unix ms
    property string localeName: ""
    // the first letter upper-case: a date that starts a label ("вт, 1 декабря" → "Вт, 1 декабря")
    property bool capitalize: false

    readonly property string formatted: new Date(now).toLocaleString(localeName !== "" ? Qt.locale(localeName) : Qt.locale(), format)
    text: capitalize && formatted.length > 0 ? formatted.charAt(0).toUpperCase() + formatted.slice(1) : formatted
}
