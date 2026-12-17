import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

/*! ***********************************************************************************************
 * TagManagementView
 * ************************************************************************************************/
UtilitiesCard {
    id: root

    /* Property Declarations */
    property TagController          tagController:          null
    property var                    addTagPopup:            null
    property NotificationController notificationController: null
    property var                    tagListModel:           []
    property GuideController        guideController:        null
    property StatusController       statusController:       null

    property RemoteOperationsSession remoteOperationsSession: null

    title: "Tags"
    icon:  Style.icons.tag
    badgeCount: root.tagListModel.length

    readonly property var filteredTags: root.filterItems(root.tagListModel, function(tag) {
        return tag.name + " " + tag.commitId
    })
    contentMatchesFilter: root.filteredTags.length > 0
    filteredCount: root.filteredTags.length

    TextEdit {
        id: clipboardHelper
        visible: false
    }

    ConfirmCommandDialog {
        id: confirmTagDialog

        onConfirmed: (context) => {
            if (context.action === "checkout")
                root.performCheckoutTag(context.tag)
            else if (context.action === "remote")
                root.performDeleteTagRemote(context.tag, context.remote)
            else
                root.performDeleteTagLocal(context.tag)
        }
    }

    /* Logic */
    function reload() {
        if (!root.tagController)
            return

        let res = root.tagController.list();
        if (res && res.success)
            root.tagListModel = res.data;
    }

    function deleteTagLocal(tag) {
        if (!root.tagController)
            return

        confirmTagDialog.ask("Delete Tag",
                             "Delete the tag '" + tag.name + "' from this repository?",
                             GitCommandText.deleteTag(tag.name),
                             "Delete Tag",
                             { action: "local", tag: tag })
    }

    function performDeleteTagLocal(tag) {
        if (!root.tagController)
            return

        let res = root.tagController.remove(tag.name);
        if (res.success) {
            if (root.notificationController)
                root.notificationController.success("Tag deleted locally", "Tag", 2000);
        }
    }

    function deleteTagRemote(tag) {
        if (!root.tagController || !root.remoteOperationsSession)
            return

        root.remoteOperationsSession.chooseTagRemote("deleteTag", tag.name, function(remote) {
            confirmTagDialog.ask("Delete Tag From Remote",
                                 "Delete the tag '" + tag.name + "' from " + remote + " and from this repository?",
                                 GitCommandText.pushDeleteTag(remote, tag.name) + " && " + GitCommandText.deleteTag(tag.name),
                                 "Delete Tag",
                                 { action: "remote", tag: tag, remote: remote })
        })
    }

    function performDeleteTagRemote(tag, remote) {
        if (!root.tagController || !root.remoteOperationsSession)
            return

        if (root.notificationController)
            root.notificationController.info("Deleting tag from " + remote + "...", "Remote", 1500);

        root.remoteOperationsSession.deleteRemoteTag(remote, tag.name, function(result) {
            if (result.success) {
                if (root.notificationController)
                    root.notificationController.success("Tag deleted from " + remote, "Success", 3000);
                root.tagController.remove(tag.name);
            } else if (root.notificationController) {
                root.notificationController.error("Failed to delete from " + remote + ": " + result.errorMessage, "Error", 5000);
            }
        })
    }

    function pushTagToRemote(tag) {
        if (!root.tagController || !root.remoteOperationsSession)
            return

        root.remoteOperationsSession.pushTag(tag.name, function(result, remote) {
            if (!root.notificationController)
                return

            if (result.success)
                root.notificationController.success("Tag pushed to " + remote, "Success", 3000)
            else
                root.notificationController.warning("Failed to push tag to " + remote + ": " + result.errorMessage, "Sync Warning", 5000);
        })
    }

    function checkoutTag(tag) {
        if (!root.tagController)
            return

        if (root.statusController && root.statusController.hasUncommittedChanges()) {
            confirmTagDialog.ask("Checkout Tag",
                                 "You have uncommitted changes. Checking out '" + tag.name + "' carries them over, "
                                 + "unless one would be overwritten; then nothing changes.",
                                 GitCommandText.checkoutTag(tag.name),
                                 "Checkout Tag",
                                 { action: "checkout", tag: tag })
            return
        }

        root.performCheckoutTag(tag)
    }

    function performCheckoutTag(tag) {
        if (!root.tagController)
            return

        let res = root.tagController.checkout(tag.name)
        if (!root.notificationController)
            return

        if (res.success)
            root.notificationController.success("Checked out tag '" + tag.name + "' (detached HEAD)", "Checkout", 3000)
        else
            root.notificationController.error(res.errorMessage || "Failed to checkout tag", "Checkout Error", 5000)
    }

    function copyTagName(tag) {
        clipboardHelper.text = tag.name
        clipboardHelper.selectAll()
        clipboardHelper.copy()
        if (root.notificationController)
            root.notificationController.success("Tag name copied to clipboard", "Tag", 2000)
    }

    function copyTagHash(tag) {
        clipboardHelper.text = tag.commitId
        clipboardHelper.selectAll()
        clipboardHelper.copy()
        if (root.notificationController)
            root.notificationController.success("Commit hash copied to clipboard", "Tag", 2000)
    }

    function buildTagMenu(tag) {
        return [
            { text: "Checkout Tag", icon: Style.icons.gitBranch, action: function() { root.checkoutTag(tag) } },
            { separator: true },

            { text: "Push Tag to Remote", icon: Style.icons.upload, action: function() { root.pushTagToRemote(tag) } },
            // { text: "Delete", icon: Style.icons.trash, color: Style.colors.deletededFile, action: function() { root.deleteTagRemote(tag) } },
                    // TODO: Task "Dynamic Remote/Local Actions"
                    //       Show this menu item only when the tag is known to be on the remote.
                    //       Requires fetching the list of remote tags (GitTag::remoteTagNames) and
                    //       comparing. Part of the same task as the inline push/delete button logic.
            { separator: true },

            { text: "Copy Tag Name",    icon: Style.icons.copy, action: function() { root.copyTagName(tag) } },
            { text: "Copy Commit Hash", icon: Style.icons.copy, action: function() { root.copyTagHash(tag) } }
        ]
    }

    content: ColumnLayout {
        anchors.fill: parent
        spacing: 8

        GuideHoverTrigger {
            guideController: root.guideController
            guideId: "tag_management_tutorial"
            guideName: "Tags"
            guideIcon: Style.icons.tag
            guidePage: "utilities"
            stepsFactory: function() {
                return [
                    {
                        targetProvider: function() { return root },
                        icon: Style.icons.tag,
                        title: "Tags Dock",
                        description: "Create and manage git tags. Click the header to expand this dock if it's collapsed.",
                        isInPopup: false,
                        activationDelay: 300,
                        onActivate: function() { root.collapsed = false }
                    },
                    {
                        targetProvider: function() { return internalListView },
                        icon: Style.icons.tag,
                        title: "Your Tags",
                        description: "Every tag in the repository is listed here. The first icon pushes the tag to the remote; the second deletes it locally. Right-click a tag for more options, such as checking it out or copying its commit hash."
                    },
                    {
                        targetProvider: function() { return addTagBtn },
                        icon: Style.icons.plus,
                        title: "Create Tag",
                        description: "Mark the current commit with a version label like v1.0.0 — handy for marking releases.",
                        commands: [{ command: "git tag <name>" }]
                    }
                ]
            }
        }

        ContextMenu {
            id: itemContextMenu
            parent: Overlay.overlay
            width: 220
        }

        ListView {
            id: internalListView
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight, 220)
            clip: true
            model: root.filteredTags

            delegate: Item {
                id: tagDelegate
                width: internalListView.width
                height: tagRow.implicitHeight + Style.dp(2)

                MouseArea {
                    id: rightClickArea
                    anchors.fill: parent
                    acceptedButtons: Qt.RightButton
                    onClicked: (mouse) => {
                        var pos = mapToItem(Overlay.overlay, mouse.x, mouse.y)
                        itemContextMenu.menuModel = root.buildTagMenu(modelData)
                        itemContextMenu.x = pos.x
                        itemContextMenu.y = pos.y
                        itemContextMenu.open()
                    }
                }

                RowLayout {
                    id: tagRow
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 6

                    // 1. Tag Icon
                    Text {
                        text: Style.icons.tag || "#"
                        font.family: Style.fontTypes.font6Pro
                        font.pixelSize: Style.appFont.mediumPt
                        color: modelData.isAnnotated ? Style.colors.utilitiesRowIconAccent
                                                     : Style.colors.utilitiesRowIcon
                        Layout.alignment: Qt.AlignVCenter
                    }

                    ScrollingText {
                        text: modelData.name
                        font.family: Style.fontTypes.inter
                        font.pixelSize: Style.appFont.smallPt
                        font.bold: true
                        color: Style.colors.utilitiesRowText

                        Layout.fillWidth: true
                    }

                    Text {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        text: modelData.commitId.substring(0, 7)
                        font.family: Style.fontTypes.inter
                        font.pixelSize: Style.appFont.captionPt
                        color: Style.colors.utilitiesRowMetaText

                        elide: Text.ElideRight
                    }

                    // 3. Push Action
                    ActionIconButton {
                        iconText: Style.icons.upload
                        textColor: Style.colors.accent
                        tooltip: "Push Tag to Remote"
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                        onClicked: root.pushTagToRemote(modelData)
                        visible: false
                        // TODO: Task "Dynamic Remote/Local Actions"
                        //       Make visible when tag is NOT on the remote.
                        //       Requires GitTag::remoteTagNames() to get the remote's tags.
                        //       Bind to: root.remoteTagNames.indexOf(modelData.name) === -1
                        //       The corresponding remote‑delete button (not yet in the code)
                        //       will be visible when the tag IS on the remote.
                    }

                    // 4. Delete Action
                    ActionIconButton {
                        iconText: Style.icons.trash
                        textColor: Style.colors.deletededFile
                        tooltip: "Delete Tag (Local Only)"
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                        onClicked: root.deleteTagLocal(modelData)
                    }
                }
            }

            onContentHeightChanged: root.pageScrollBlocking = internalListView.contentHeight > internalListView.height + 1

            // Empty State
            Label {
                anchors.centerIn: parent
                text: "No tags available"
                color: Style.colors.utilitiesEmptyStateText
                visible: internalListView.count === 0
                font.pixelSize: Style.appFont.smallPt
            }
        }

        // Create Tag Button
        DashedButton {
            id: addTagBtn
            Layout.fillWidth: true
            Layout.topMargin: Style.dp(2)

            text: "Create Tag"

            onClicked: {
                if (root.addTagPopup) {
                    root.addTagPopup.tagController = root.tagController;
                    root.addTagPopup.open();
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.NoButton
            }
        }
    }

    /* Event Handling */

    onTagControllerChanged: root.reload()


    Component.onCompleted: root.reload()
}
