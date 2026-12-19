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

    //! The remote's tags, listed by the session; see RemoteOperationsSession.remoteTags
    readonly property var    remoteTags:       root.remoteOperationsSession?.remoteTags ?? []
    readonly property bool   remoteTagsKnown:  root.remoteOperationsSession?.remoteTagsKnown ?? false
    readonly property string remoteTagsRemote: root.remoteOperationsSession?.remoteTagsRemote ?? ""
    //! The remote is still being asked: no row offers Push or Delete from Remote until it answers
    readonly property bool   remoteTagsLoading: root.remoteOperationsSession?.remoteTagsLoading ?? false
    //! Why the remote couldn't be checked, in a sentence; empty when it could
    readonly property string remoteTagsProblem: root.remoteOperationsSession?.remoteTagsProblem ?? ""
    readonly property string remoteTagsError:   root.remoteOperationsSession?.remoteTagsError ?? ""
    //! Tags being pushed or deleted from the remote right now: name -> "push" or "delete"
    readonly property var    tagOperations:     root.remoteOperationsSession?.tagOperations ?? ({})
    //! The remote exists but its tags couldn't be listed: no row can say whether it is pushed
    readonly property bool   remoteTagsFailed:  !root.remoteTagsKnown && !root.remoteTagsLoading
                                                && root.remoteTagsRemote !== "" && root.remoteTagsError !== ""

    //! Local tags and the remote's, one row per name, each marked isLocal / isRemote.
    //! A tag deleted locally stays listed while the remote still has it.
    readonly property var allTags: {
        let remoteNames = new Set(root.remoteTags.map(tag => tag.name))
        let localNames  = new Set()

        let rows = []
        for (let tag of root.tagListModel) {
            localNames.add(tag.name)
            rows.push(Object.assign({}, tag, { isLocal: true, isRemote: remoteNames.has(tag.name) }))
        }

        for (let tag of root.remoteTags) {
            if (!localNames.has(tag.name))
                rows.push({ name: tag.name, commitId: tag.commitId || "", message: "", isAnnotated: false,
                            isLocal: false, isRemote: true })
        }

        return rows.sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
    }

    title: "Tags"
    icon:  Style.icons.tag
    badgeCount: root.allTags.length

    readonly property var filteredTags: root.filterItems(root.allTags, function(tag) {
        return tag.name + " " + tag.commitId
    })
    contentMatchesFilter: root.filteredTags.length > 0
    filteredCount: root.filteredTags.length

    TextEdit {
        id: clipboardHelper
        visible: false
    }

    //! About the widest short hash (hex only), so the hash column has one width on every row
    TextMetrics {
        id: hashMetrics
        text: "ddddddd"
        font.family: Style.fontTypes.inter
        font.pixelSize: Style.appFont.captionPt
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

    //! "In this repository and on origin", for the row's local/remote marker.
    function presenceText(tag) {
        let remote = root.remoteTagsRemote || "the remote"
        if (!tag.isLocal)
            return "Only on " + remote + " - deleted from this repository"
        if (tag.isRemote)
            return "In this repository and on " + remote
        if (root.remoteTagsLoading)
            return "In this repository; checking " + remote + "…"
        if (root.remoteTagsFailed)
            return "In this repository; not checked against " + remote + " - " + root.remoteTagsProblem
        if (!root.remoteTagsKnown)
            return root.remoteTagsRemote !== "" ? "In this repository; couldn't check " + remote
                                                : "In this repository; there is no remote"
        return "Only in this repository - not pushed to " + remote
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
            root.reload()
            if (root.notificationController)
                root.notificationController.success("Tag deleted locally", "Tag", 2000);
        }
    }

    function deleteTagRemote(tag) {
        if (!root.tagController || !root.remoteOperationsSession)
            return

        root.remoteOperationsSession.chooseTagRemote("deleteTag", tag.name, function(remote) {
            // A tag that is only on the remote has no local copy left to delete
            confirmTagDialog.ask("Delete Tag From Remote",
                                 tag.isLocal ? "Delete the tag '" + tag.name + "' from " + remote + " and from this repository?"
                                             : "Delete the tag '" + tag.name + "' from " + remote + "?",
                                 GitCommandText.pushDeleteTag(remote, tag.name)
                                 + (tag.isLocal ? " && " + GitCommandText.deleteTag(tag.name) : ""),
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
                if (tag.isLocal) {
                    root.tagController.remove(tag.name);
                    root.reload()
                }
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
                                 tag.isLocal ? GitCommandText.checkoutTag(tag.name) : GitCommandText.checkoutCommit(tag.commitId),
                                 "Checkout Tag",
                                 { action: "checkout", tag: tag })
            return
        }

        root.performCheckoutTag(tag)
    }

    function performCheckoutTag(tag) {
        if (!root.tagController)
            return

        // A tag only on the remote has no ref here: its commit is checked out instead
        let res = root.tagController.checkout(tag.name, tag.isLocal ? "" : tag.commitId)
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
        let operation = root.tagOperations[tag.name] || ""
        // When the remote's tags are unknown, offer both rather than hide the remote delete
        let unknown = !root.remoteTagsKnown && !root.remoteTagsLoading && root.remoteTagsRemote !== ""

        let menu = [
            { text: "Checkout Tag", icon: Style.icons.gitBranch, action: function() { root.checkoutTag(tag) } },
            { separator: true }
        ]

        let idle = !root.remoteTagsLoading && operation === ""

        if (operation === "push")
            menu.push({ text: "Pushing…", icon: Style.icons.upload, enabled: false })
        else if (operation === "delete")
            menu.push({ text: "Deleting from remote…", icon: Style.icons.trash, enabled: false })
        else if (root.remoteTagsLoading)
            menu.push({ text: "Checking " + root.remoteTagsRemote + "…", icon: Style.icons.refresh, enabled: false })
        else if (root.remoteTagsFailed)
            menu.push({ text: "Couldn't check " + root.remoteTagsRemote, icon: Style.icons.info, enabled: false })

        if (idle && tag.isLocal && !tag.isRemote)
            menu.push({ text: "Push Tag to Remote", icon: Style.icons.upload, action: function() { root.pushTagToRemote(tag) } })
        if (idle && (tag.isRemote || unknown))
            menu.push({ text: "Delete Tag from Remote", icon: Style.icons.trash, color: Style.colors.contextMenuDanger,
                        action: function() { root.deleteTagRemote(tag) } })

        return menu.concat([
            { separator: true },

            { text: "Copy Tag Name",    icon: Style.icons.copy, action: function() { root.copyTagName(tag) } },
            { text: "Copy Commit Hash", icon: Style.icons.copy, action: function() { root.copyTagHash(tag) } }
        ])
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
                        description: "Every tag in this repository or on the remote is listed here. The laptop and cloud marks show where each tag is: only here, only on the remote, or both. Push a tag the remote doesn't have yet, delete it from the remote (red), or delete it only here (amber). An info mark means the remote couldn't be checked: hover it to see why. Right-click a tag for more options, such as checking it out or copying its commit hash."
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

                //! "push" or "delete" while this tag is being pushed or deleted from the remote
                readonly property string operation: root.tagOperations[modelData.name] || ""
                readonly property bool   busy:      tagDelegate.operation !== ""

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
                        font.italic: !modelData.isLocal
                        color: modelData.isLocal ? Style.colors.utilitiesRowText
                                                 : Style.colors.utilitiesRowSubText
                        opacity: tagDelegate.busy ? 0.55 : 1

                        Behavior on opacity { NumberAnimation { duration: 200 } }

                        Layout.fillWidth: true
                    }

                    // The columns after the name keep a fixed width, so markers, hashes and
                    // buttons line up from row to row whichever of them a row shows.

                    // 2. Where the tag is: laptop = this repository, cloud = the remote
                    Item {
                        Layout.preferredWidth: presenceRow.implicitWidth
                        Layout.preferredHeight: presenceRow.implicitHeight
                        Layout.alignment: Qt.AlignVCenter

                        Row {
                            id: presenceRow
                            spacing: 3

                            Text {
                                width: Style.dp(12)
                                horizontalAlignment: Text.AlignHCenter
                                text: Style.icons.laptop
                                font.family: Style.fontTypes.font6Pro
                                font.styleName: "Solid"
                                font.pixelSize: Style.appFont.captionPt
                                color: modelData.isLocal ? Style.colors.utilitiesActionIconActive
                                                         : Style.colors.utilitiesRowSubText
                                opacity: modelData.isLocal ? 1 : 0.35
                            }

                            Text {
                                width: Style.dp(12)
                                horizontalAlignment: Text.AlignHCenter
                                text: Style.icons.cloud
                                font.family: Style.fontTypes.font6Pro
                                font.styleName: "Solid"
                                font.pixelSize: Style.appFont.captionPt
                                color: modelData.isRemote ? Style.colors.utilitiesActionIconActive
                                                          : Style.colors.utilitiesRowSubText
                                // Pulses while the remote is being checked; hidden, not faded,
                                // when the remote's tags couldn't be listed
                                opacity: modelData.isRemote     ? 1
                                       : root.remoteTagsLoading ? pulse
                                       : root.remoteTagsKnown   ? 0.35 : 0

                                property real pulse: 0.15

                                SequentialAnimation on pulse {
                                    running: root.remoteTagsLoading
                                    loops: Animation.Infinite
                                    NumberAnimation { from: 0.15; to: 0.6; duration: 600; easing.type: Easing.InOutQuad }
                                    NumberAnimation { from: 0.6; to: 0.15; duration: 600; easing.type: Easing.InOutQuad }
                                }
                            }
                        }

                        HoverHandler {
                            id: presenceHover
                        }

                        AppToolTip {
                            visible: presenceHover.hovered
                            delay: 300
                            text: root.presenceText(modelData)
                        }
                    }

                    Text {
                        Layout.preferredWidth: hashMetrics.advanceWidth
                        Layout.alignment: Qt.AlignVCenter
                        text: modelData.commitId.substring(0, 7)
                        font: hashMetrics.font
                        color: Style.colors.utilitiesRowMetaText
                    }

                    // 3. Remote slot: push a local tag the remote doesn't have, or delete it
                    //    from the remote (red: it changes the remote for everyone). While the
                    //    remote is being checked, a spinner: neither is known to be right yet.
                    //    When it couldn't be checked, an info mark that says why.
                    Item {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignVCenter

                        // Pushing: the arrow keeps rising and fading, as if sent up
                        Text {
                            id: pushingArrow
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: tagDelegate.operation === "push"
                            text: Style.icons.upload
                            font.family: Style.fontTypes.font6Pro
                            font.styleName: "Solid"
                            font.pixelSize: Style.appFont.defaultPt
                            color: Style.colors.utilitiesActionIconActive

                            property real rise: 0
                            y: (parent.height - height) / 2 + 5 - rise * 10
                            opacity: rise < 0.2 ? rise * 5 : 1 - (rise - 0.2) / 0.8

                            NumberAnimation on rise {
                                running: pushingArrow.visible
                                loops: Animation.Infinite
                                from: 0
                                to: 1
                                duration: 900
                                easing.type: Easing.OutQuad
                            }
                        }

                        // Deleting from the remote: the red trash wobbles
                        Text {
                            id: deletingTrash
                            anchors.centerIn: parent
                            visible: tagDelegate.operation === "delete"
                            text: Style.icons.trash
                            font.family: Style.fontTypes.font6Pro
                            font.styleName: "Solid"
                            font.pixelSize: Style.appFont.defaultPt
                            color: Style.colors.utilitiesActionIconDanger
                            transformOrigin: Item.Bottom

                            SequentialAnimation on rotation {
                                running: deletingTrash.visible
                                loops: Animation.Infinite
                                NumberAnimation { from: 0;   to: -14; duration: 120; easing.type: Easing.OutQuad }
                                NumberAnimation { from: -14; to: 14;  duration: 240; easing.type: Easing.InOutQuad }
                                NumberAnimation { from: 14;  to: 0;   duration: 120; easing.type: Easing.InQuad }
                                PauseAnimation  { duration: 350 }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: root.remoteTagsLoading && !tagDelegate.busy
                            text: Style.icons.refresh
                            font.family: Style.fontTypes.font6Pro
                            font.styleName: "Solid"
                            font.pixelSize: Style.appFont.captionPt
                            color: Style.colors.utilitiesRowSubText

                            RotationAnimator on rotation {
                                running: root.remoteTagsLoading
                                loops: Animation.Infinite
                                from: 0
                                to: 360
                                duration: 1000
                            }
                        }

                        Text {
                            id: syncInfo
                            anchors.fill: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            visible: root.remoteTagsFailed && modelData.isLocal && !tagDelegate.busy
                            text: Style.icons.info
                            font.family: Style.fontTypes.font6Pro
                            font.styleName: "Solid"
                            font.pixelSize: Style.appFont.defaultPt
                            color: syncInfoHover.hovered ? Style.colors.utilitiesActionIconActive
                                                         : Style.colors.utilitiesActionIcon

                            HoverHandler {
                                id: syncInfoHover
                            }

                            AppToolTip {
                                visible: syncInfoHover.hovered
                                delay: 200
                                text: "Not checked against " + root.remoteTagsRemote + "\n"
                                      + root.remoteTagsProblem + "\n\n"
                                      + "Git said: " + root.remoteTagsError + "\n\n"
                                      + "Fetch to check again: once a fetch works, this tag shows whether "
                                      + root.remoteTagsRemote + " has it."
                            }
                        }

                        ActionIconButton {
                            anchors.fill: parent
                            iconText: Style.icons.upload
                            textColor: Style.colors.utilitiesActionIconActive
                            tooltip: "Push Tag to Remote"
                            // Only once the remote said it doesn't have the tag: when it couldn't
                            // be asked, the info mark takes this place instead
                            visible: root.remoteTagsKnown && modelData.isLocal && !modelData.isRemote
                                     && !tagDelegate.busy

                            onClicked: root.pushTagToRemote(modelData)
                        }

                        ActionIconButton {
                            anchors.fill: parent
                            iconText: Style.icons.trash
                            textColor: enabled ? Style.colors.utilitiesActionIconDanger
                                               : Style.colors.disabledButton
                            tooltip: "Delete Tag from Remote"
                            visible: !root.remoteTagsLoading && modelData.isRemote && !tagDelegate.busy

                            onClicked: root.deleteTagRemote(modelData)
                        }
                    }

                    // 4. Local slot, amber: only this repository changes. Disabled for a tag
                    //    that is only on the remote.
                    Item {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignVCenter

                        ActionIconButton {
                            anchors.fill: parent
                            iconText: Style.icons.trash
                            // Grey when disabled: a faded amber still reads as a live button
                            textColor: enabled ? Style.colors.utilitiesActionIconWarning
                                               : Style.colors.disabledButton
                            tooltip: "Delete Tag (Local Only)"
                            enabled: modelData.isLocal && !tagDelegate.busy

                            onClicked: root.deleteTagLocal(modelData)
                        }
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
