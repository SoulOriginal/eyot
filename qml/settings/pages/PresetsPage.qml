// SPDX-License-Identifier: GPL-3.0-or-later
// Presets: every preset with Use, Duplicate, Rename, Export and Delete;
// Import from a JSON file; Restore factory settings. File operations happen at once; choosing a
// preset waits for Apply like every other setting.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Kirigami.ScrollablePage {
    id: page

    required property var store
    property string exportId: ""
    property string renameId: ""

    title: qsTr("Presets")

    actions: [
        Kirigami.Action {
            icon.name: "document-import"
            text: qsTr("Import…")
            onTriggered: importDialog.open()
        },
        Kirigami.Action {
            icon.name: "edit-reset"
            text: qsTr("Restore factory settings…")
            onTriggered: factoryDialog.open()
        }
    ]

    ListView {
        id: list
        model: page.store.presets
        delegate: QQC2.ItemDelegate {
            id: row
            required property var modelData
            readonly property var deletable: page.store.canDelete(row.modelData.id)
            width: ListView.view.width
            highlighted: row.modelData.active
            onClicked: page.store.selectPreset(row.modelData.id)
            contentItem: RowLayout {
                spacing: Kirigami.Units.largeSpacing
                Kirigami.Icon {
                    source: row.modelData.active ? "checkmark" : (row.modelData.builtin ? "emblem-locked" : "document-properties")
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: row.modelData.name + (row.modelData.builtin ? "  ·  " + qsTr("built in") : "")
                              + (row.modelData.saved ? "" : "  ·  " + qsTr("not applied yet"))
                        font.bold: row.modelData.active
                        elide: Text.ElideRight
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: row.modelData.description !== "" ? row.modelData.description
                              : (row.modelData["extends"] ? qsTr("Based on “%1”").arg(row.modelData["extends"]) : row.modelData.id)
                        opacity: 0.7
                        elide: Text.ElideRight
                        font: Kirigami.Theme.smallFont
                    }
                }
                QQC2.ToolButton {
                    icon.name: "edit-copy"
                    onClicked: page.store.duplicate(row.modelData.id)
                    Accessible.name: qsTr("Duplicate")
                    QQC2.ToolTip.text: Accessible.name
                    QQC2.ToolTip.visible: hovered
                }
                QQC2.ToolButton {
                    icon.name: "edit-rename"
                    visible: !row.modelData.builtin
                    onClicked: {
                        page.renameId = row.modelData.id;
                        renameField.text = row.modelData.name;
                        renameDialog.open();
                    }
                    Accessible.name: qsTr("Rename")
                    QQC2.ToolTip.text: Accessible.name
                    QQC2.ToolTip.visible: hovered
                }
                QQC2.ToolButton {
                    icon.name: "document-export"
                    onClicked: {
                        page.exportId = row.modelData.id;
                        exportDialog.selectedFile = "file:///" + row.modelData.id + ".json";
                        exportDialog.open();
                    }
                    Accessible.name: qsTr("Export")
                    QQC2.ToolTip.text: Accessible.name
                    QQC2.ToolTip.visible: hovered
                }
                QQC2.ToolButton {
                    icon.name: "edit-delete"
                    visible: !row.modelData.builtin
                    enabled: row.deletable.ok
                    onClicked: page.store.remove(row.modelData.id)
                    Accessible.name: qsTr("Delete")
                    QQC2.ToolTip.text: row.deletable.reason === "active" ? qsTr("In use: choose another preset first")
                                       : row.deletable.reason === "parent" ? qsTr("Another preset is based on it") : qsTr("Delete")
                    QQC2.ToolTip.visible: hovered
                }
            }
        }
    }

    FileDialog {
        id: importDialog
        title: qsTr("Import a preset")
        nameFilters: [qsTr("Eyot presets (*.json)")]
        onAccepted: page.store.importFrom(selectedFile.toString())
    }

    FileDialog {
        id: exportDialog
        title: qsTr("Export the preset")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [qsTr("Eyot presets (*.json)")]
        onAccepted: page.store.exportTo(page.exportId, selectedFile.toString(), page.exportId === page.store.activePreset)
    }

    Kirigami.PromptDialog {
        id: renameDialog
        title: qsTr("Rename the preset")
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        QQC2.TextField {
            id: renameField
            maximumLength: 64
        }
        onAccepted: page.store.rename(page.renameId, renameField.text)
    }

    Kirigami.PromptDialog {
        id: factoryDialog
        title: qsTr("Restore factory settings?")
        subtitle: qsTr("All settings go back to their defaults and the island uses the “Three parts” preset again.")
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        QQC2.CheckBox {
            id: alsoPresets
            text: qsTr("Also delete my presets")
        }
        onAccepted: page.store.factoryReset(alsoPresets.checked)
    }
}
