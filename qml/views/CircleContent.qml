// SPDX-License-Identifier: GPL-3.0-or-later
//
// Content of a detached circle (minimal): the activity's minimal slot, with
// the short countdown form.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"
import "slots.mjs" as Slots

DissolveItem {
    id: root

    property var st: null
    property var activity: null
    property var fixedNow: null
    property var motionOptions: null

    readonly property var slotData: activity ? Slots.minimalSlot(activity) : null
    readonly property real slotSize: st ? st.minimal.size - 2 * st.shape.contentInset : 24
    readonly property real contentWidth: Math.ceil(slot.implicitWidth)

    implicitWidth: contentWidth
    implicitHeight: st ? st.minimal.size : 37

    Accessible.role: Accessible.Button
    Accessible.name: activity ? String(activity.title || activity.id) : ""

    SlotItem {
        id: slot
        anchors.centerIn: parent
        slot: root.slotData
        st: root.st
        size: root.slotSize
        shortForm: true
        fontSize: root.st ? root.st.font.titleSize : 13
        accentColor: root.activity && typeof root.activity.accent === "string" && root.activity.accent.charAt(0) === "#"
                     ? root.activity.accent : (root.st ? root.st.color.accent : "white")
        imageRadius: root.st ? root.st.media.artRadius : 6
        fixedNow: root.fixedNow
        motionOptions: root.motionOptions
    }
}
