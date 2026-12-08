import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

/*! ***********************************************************************************************
 * CommittingPageHeader
 * ************************************************************************************************/
RowLayout {
    id: headerRow

    /* Property Declarations
     * ****************************************************************************************/
    property          BranchController       branchController:          null
    property          NotificationController notificationController:    null
    property          RemoteController       remoteController:          null
    property          GuideController        guideController:           null
    property          GitStateNotifier       gitStateNotifier:          null
    property          RemoteOperationsSession remoteOperationsSession:  null
    readonly property bool                   compact:                   parent.width < 550

    /* Object Properties
     * ****************************************************************************************/
    anchors.fill: parent
    anchors.leftMargin: parent.width < Style.appHeight ? 8 : 14
    anchors.rightMargin: parent.width < Style.appHeight ? 4 : 5
    spacing: 7

    /* Signals
     * ****************************************************************************************/
    signal pullRequested()
    signal pushRequested(bool force)
    signal fetchRequested()

    /* Children
     * ****************************************************************************************/
    TextEdit {
        id: clipboardHelper
        visible: false
    }

    HoverHandler {
        id: rowHover
    }

    IconButton {
        id: branchChip

        property string headName: headerRow.branchController ? headerRow.branchController.getDisplayBranchName() : ""
        property bool   headDetached: headerRow.branchController ? headerRow.branchController.isHeadDetached() : false

        backgroundColor: Style.colors.headerButtonBackground
        hoverBackgroundColor: Style.colors.headerButtonBackgroundHover
        borderColor: Style.colors.headerButtonBorder
        borderWidth: 1
        Layout.preferredHeight: 25
        maximumWidth: 150

        topPadding      : 4
        bottomPadding   : 4
        leftPadding     : 10
        rightPadding    : 10

        text: branchChip.headDetached ? `HEAD detached at ${branchChip.headName}` : branchChip.headName
        tooltip: branchChip.headDetached ? "You are not on a branch. Commits made here belong to no branch until you create one."
                                         : ""
        visible: !headerRow.compact
        solidIcon: true

        icon.name   : branchChip.headDetached ? Style.icons.warning : Style.icons.branch
        icon.width  : Style.appFont.smallPt
        icon.height : Style.appFont.smallPt
        icon.color  : branchChip.headDetached ? Style.colors.warning : Style.colors.branchAccent

        font.family : Style.fontTypes.jetBrainsMono
        font.weight : Font.Medium
        font.pixelSize: Style.appFont.smallPt

        background: Rectangle {
            radius: 5
            color: Style.colors.secondaryBackground
            border.width: 1
            border.color: Style.colors.chipBorder
        }

        Connections {
            target: headerRow.gitStateNotifier
            function onRepositoryChanged() {
                branchChip.headName     = headerRow.branchController ? headerRow.branchController.getDisplayBranchName() : ""
                branchChip.headDetached = headerRow.branchController ? headerRow.branchController.isHeadDetached() : false
            }
        }

        onClicked: {
            clipboardHelper.text = branchChip.headName
            clipboardHelper.selectAll()
            clipboardHelper.copy()

            let what = branchChip.headDetached ? "commit hash" : "branch name"
            headerRow.notificationController.success(`${what} : ${branchChip.headName} copied to clipboard`)
        }

        MouseArea {
            acceptedButtons: Qt.NoButton
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
        }
    }

    IconButton {
        id: pullBtn
        backgroundColor: Style.colors.headerButtonBackground
        hoverBackgroundColor: Style.colors.headerButtonBackgroundHover
        borderColor: Style.colors.headerButtonBorder
        borderWidth: 1
        Layout.preferredHeight: 26

        topPadding      : 5
        bottomPadding   : 5
        leftPadding     : 10
        rightPadding    : 10
        spacing         : 4

        text    : "Pull"
        tooltip : headerRow.remoteOperationsSession?.pullTooltip ?? ""
        display : headerRow.compact ? IconButton.IconOnly : IconButton.TextBesideIcon
        enabled : headerRow.remoteOperationsSession?.canPull ?? false

        hoveredWhileDisabled: headerRow.isHovered(pullBtn)

        solidIcon   : true
        icon.name   : Style.icons.arrowDown
        icon.width  : Style.appFont.smallPt
        icon.height : Style.appFont.smallPt
        icon.color  : Style.colors.chipText

        font.family     : Style.fontTypes.inter
        font.pixelSize  : Style.appFont.mediumPt
        font.weight     : Font.Medium


        background: Rectangle {
            radius: 5
            color: pullBtn.down ? Style.colors.surfaceMuted :
                   pullBtn.hovered ? Style.colors.cardBackground : Style.colors.secondaryBackground
            border.width: 1
            border.color: Style.colors.chipBorder
        }

        onClicked: headerRow.pullRequested()

        MouseArea {
            acceptedButtons: Qt.NoButton
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
        }
    }

    IconButton {
        id: pushBtnHeader
        Layout.preferredHeight: 26
        Layout.minimumWidth: 30

        topPadding      : 5
        bottomPadding   : 5
        leftPadding     : 10
        rightPadding    : 10
        spacing         : 4

        Material.accent: Style.colors.accent

        property bool isBusy: remoteController?.pushInProgress && !remoteController?.forcePush

        text    : !isBusy ? (headerRow.remoteOperationsSession?.pushLabel ?? "Push") : ""
        tooltip : !isBusy ? (headerRow.remoteOperationsSession?.pushTooltip ?? "") : "Pushing..."
        display : headerRow.compact ? IconButton.IconOnly : IconButton.TextBesideIcon
        enabled : headerRow.remoteOperationsSession?.canPush ?? false

        hoveredWhileDisabled: headerRow.isHovered(pushBtnHeader)

        solidIcon   : true
        icon.name   : !isBusy ? Style.icons.arrowUp : ""
        icon.width  : Style.appFont.smallPt
        icon.height : Style.appFont.smallPt
        icon.color  : Style.colors.chipText

        font.family     : Style.fontTypes.inter
        font.pixelSize  : Style.appFont.mediumPt
        font.weight     : Font.Medium

        background: Rectangle {
            radius: 5
            color: pushBtnHeader.down ? Style.colors.surfaceMuted :
                   pushBtnHeader.hovered ? Style.colors.headerButtonBackgroundHover : Style.colors.headerButtonBackground
            border.width: 1
            border.color: Style.colors.headerButtonBorder
        }

        BusyWaiter {
            id: pushBusyIndicator
            compact: true
            anchors.centerIn: parent
            width: Style.dp(16)
            height: Style.dp(16)
            running: pushBtnHeader.isBusy
            visible: pushBtnHeader.isBusy
        }

        onClicked: {
            headerRow.pushRequested(false)
        }

        MouseArea {
            acceptedButtons: Qt.NoButton
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
        }
    }

    Item {
        Layout.fillWidth: true
    }

    IconButton {
        id: fetchBtnHeader
        backgroundColor: Style.colors.headerButtonBackground
        hoverBackgroundColor: Style.colors.headerButtonBackgroundHover
        borderColor: Style.colors.headerButtonBorder
        borderWidth: 1
        Layout.preferredHeight: 26

        topPadding      : 5
        bottomPadding   : 5
        leftPadding     : 10
        rightPadding    : 10
        spacing         : 4

        text    : "Fetch"
        tooltip : headerRow.remoteOperationsSession?.fetchTooltip ?? ""
        display : headerRow.compact ? IconButton.IconOnly : IconButton.TextBesideIcon
        enabled : headerRow.remoteOperationsSession?.canFetch ?? false

        hoveredWhileDisabled: headerRow.isHovered(fetchBtnHeader)

        solidIcon   : true
        icon.name   : Style.icons.download
        icon.width  : Style.appFont.smallPt
        icon.height : Style.appFont.smallPt
        icon.color  : Style.colors.chipText

        font.family     : Style.fontTypes.inter
        font.pixelSize  : Style.appFont.mediumPt
        font.weight     : Font.Medium


        background: Rectangle {
            radius: 5
            color: fetchBtnHeader.down ? Style.colors.surfaceMuted :
                   fetchBtnHeader.hovered ? Style.colors.cardBackground : Style.colors.secondaryBackground
            border.width: 1
            border.color: Style.colors.chipBorder
        }

        onClicked: headerRow.fetchRequested()

        MouseArea {
            acceptedButtons: Qt.NoButton
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
        }
    }

    IconButton {
        id: pushForceBtnHeader
        Layout.preferredHeight: 26
        Layout.minimumWidth: 30

        topPadding      : 5
        bottomPadding   : 5
        leftPadding     : 10
        rightPadding    : 10
        spacing         : 4

        Material.accent: Style.colors.accent

        property bool isBusy: remoteController?.pushInProgress && remoteController?.forcePush

        text    : !isBusy ? "Force Push" : ""
        tooltip : !isBusy ? (headerRow.remoteOperationsSession?.forcePushTooltip ?? "") : "Force Pushing..."
        display : headerRow.compact ? IconButton.IconOnly : IconButton.TextBesideIcon
        enabled : headerRow.remoteOperationsSession?.canPush ?? false

        hoveredWhileDisabled: headerRow.isHovered(pushForceBtnHeader)

        solidIcon   : true
        icon.name   : !isBusy ? Style.icons.arrowUp : ""
        icon.width  : Style.appFont.smallPt
        icon.height : Style.appFont.smallPt
        icon.color  : Style.colors.forcePushText

        font.family     : Style.fontTypes.inter
        font.pixelSize  : Style.appFont.mediumPt
        font.weight     : Font.Medium

        background: Rectangle {
            radius: 5
            color: pushForceBtnHeader.down ? Style.colors.surfaceMuted :
                   pushForceBtnHeader.hovered ? Style.colors.headerButtonBackgroundHover : Style.colors.headerButtonBackground
            border.width: 1
            border.color: Style.colors.headerButtonBorder
        }

        BusyWaiter {
            id: pushForceBusyIndicator
            compact: true
            anchors.centerIn: parent
            width: Style.dp(16)
            height: Style.dp(16)
            running: pushForceBtnHeader.isBusy
            visible: pushForceBtnHeader.isBusy
        }

        onClicked: {
            headerRow.pushRequested(true)
        }

        MouseArea {
            acceptedButtons: Qt.NoButton
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
        }
    }

    /* Guide
     * ****************************************************************************************/
    GuideHoverTrigger {
        guideController: headerRow.guideController
        guideId: "committing_header_tutorial"
        guideName: "Local Changes Header"
        guideIcon: Style.icons.arrowUp
        guidePage: "committing"
        stepsFactory: function() {
            var steps = []
            if (!headerRow.compact) {
                steps.push({
                    targetProvider: function() { return branchChip },
                    icon: Style.icons.branch,
                    title: "Current Branch",
                    description: "Shows the branch you are committing to. Click to copy the name to the clipboard — handy for PR titles or referencing in messages."
                })
            }
            steps.push({
                targetProvider: function() { return pullBtn },
                icon: Style.icons.arrowDown,
                title: "Pull",
                description: "Downloads commits from the remote and merges them into your current branch. Run this before starting work to stay in sync with your team.",
                commands: [{ command: "git pull" }]
            })
            steps.push({
                targetProvider: function() { return pushBtnHeader },
                icon: Style.icons.arrowUp,
                title: "Push",
                description: "Uploads your local commits to the remote so teammates can fetch or pull them. Only commits that are already saved locally will be sent.",
                commands: [{ command: "git push" }]
            })
            steps.push({
                targetProvider: function() { return fetchBtnHeader },
                icon: Style.icons.download,
                title: "Fetch",
                description: "Downloads all remote changes and updates your remote-tracking branches without touching your working tree or current branch. Always safe to run.",
                commands: [{ command: "git fetch --all" }]
            })
            steps.push({
                targetProvider: function() { return pushForceBtnHeader },
                icon: Style.icons.arrowUp,
                title: "Force Push",
                description: "Rewrites the remote branch with your local history. --force-with-lease is safer than --force: it aborts automatically if someone else has pushed since your last fetch, protecting their work.",
                commands: [{ command: "git push --force-with-lease" }]
            })
            return steps
        }
    }

    /* Functions
     * ****************************************************************************************/
    function isHovered(item) {
        if (!rowHover.hovered || !item)
            return false

        return item.contains(item.mapFromItem(headerRow, rowHover.point.position))
    }
}
