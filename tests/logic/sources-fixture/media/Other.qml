// SPDX-License-Identifier: GPL-3.0-or-later
// Test source: plain environment values and a status key of its own.
import QtQuick
import "../../../../qml/sources"

EyotSource {
    sourceId: "other"
    environment: ({ dnd: true, status: { other: 1 } })
}
