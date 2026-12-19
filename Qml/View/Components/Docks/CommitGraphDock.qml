import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

import "qrc:/GitEase/Qml/Core/Scripts/GraphLayout.js"            as GraphLayout
import "qrc:/GitEase/Qml/Core/Scripts/GraphUtils.js"             as GraphUtils
import "qrc:/GitEase/Qml/Core/Scripts/CommitGraphRouting.js"     as Routing
import "qrc:/GitEase/Qml/Core/Scripts/CommitGraphDataLoader.js"  as DataLoader
import "qrc:/GitEase/Qml/Core/Scripts/CommitGraphFilter.js"      as Filter
import "qrc:/GitEase/Qml/Core/Scripts/CommitGraphNavigation.js"  as Navigation
import "qrc:/GitEase/Qml/Core/Scripts/CommitGraphMenuBuilder.js" as MenuBuilder
import "qrc:/GitEase/Qml/Core/Scripts/AsyncGit.js"               as AsyncGit

/*! ***********************************************************************************************
 * CommitGraphDock
 * ************************************************************************************************/

DetachablePanel {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property AppModel               appModel                : null

    property BranchController       branchController        : null
    property RemoteController        remoteController       : null
    property MergeController        mergeController         : null
    property RebaseController       rebaseController        : null
    property CherryPickController   cherryPickController    : null
    property ConflictController     conflictController      : null
    property TagController          tagController           : null
    property StatusController       statusController        : null
    property CommitController       commitController        : null
    property RepositoryController   repositoryController    : null
    property NotificationController notificationController  : null
    property StashController        stashController         : null
    property ResetController        resetController         : null
    property TerminalController     terminalController      : null
    property LayoutController       layoutController        : null
    property var                    pluginController        : null
    property GitTreeController      gitTreeController       : null
    property TextDirectionController textDirectionController : null
    property IdentityGuard          identityGuard           : null


    property AddBranchPopup          addBranchPopup         : null
    property AddTagPopup             addTagPopup            : null

    property RemoteOperationsSession remoteOperationsSession: null
    property string pendingMergeSource: ""
    property var    allCommits      : []
    property var    commits         : []
    property var    allCommitsHash  : ({})
    property string headHash        : ""

    property var selectedCommitHashes   : []
    property var selectedCommit         : null
    property int lastSelectedIndex      : -1

    property string navigationRule  : "Commit"
    property string filterText      : ""
    property string filterStartDate : ""
    property string filterEndDate   : ""
    property var    filterMode      : []
    property string branchFilter    : ""
    property string branchFilterHeadHash: ""

    property int    pageSize        : 200
    property int    commitsOffset   : 0
    property bool   isLoadingMore   : false
    property bool   loadMoreIndicatorVisible: false
    property bool   hasMoreCommits  : true

    property bool   isLoadingRepo   : false
    property bool   loadingRepoVisible: false

    property real   lastContentY            : 0
    property var    deferredReload          : null
    property real   pendingRestoreContentY  : -1
    property real   restoreDestinationY     : -1
    property bool   suppressContentYTracking: false
    property bool   scrollRestoreScheduled  : false

    property int    reloadToken     : 0

    property var commitPositions    : ({})
    property var graphRows          : []
    property int commitItemHeight   : 24
    property int commitItemSpacing  : 4
    property int columnSpacing      : 30

    // Fixed columns are user-resizable; Message always fills the remaining width so
    // header cells and row cells stay pixel-aligned (ratios never sum over/under 100%).
    readonly property int defaultColGraphWidth     : 96
    readonly property int defaultColBranchTagWidth : 168
    readonly property int defaultColAuthorWidth    : 110
    readonly property int defaultColDateWidth      : 140

    property int commitsColGraphWidth       : root.defaultColGraphWidth
    property int commitsColBranchTagWidth   : root.defaultColBranchTagWidth
    property int commitsColAuthorWidth      : root.defaultColAuthorWidth
    property int commitsColDateWidth        : root.defaultColDateWidth
    property bool graphWidthUserAdjusted    : false

    readonly property int minColGraphWidth      : 60
    readonly property int minColBranchTagWidth  : 80
    readonly property int minColMessageWidth    : 120
    readonly property int minColAuthorWidth     : 70
    readonly property int minColDateWidth       : 100

    readonly property int commitsColContentWidth: Math.max(0, Math.floor(root.activeItem.width))
    readonly property int commitsColFixedWidth  : root.commitsColGraphWidth
                                                  + root.commitsColBranchTagWidth
                                                  + root.commitsColAuthorWidth
                                                  + root.commitsColDateWidth
    readonly property int commitsColMessageWidth: Math.max(root.minColMessageWidth,
                                                           root.commitsColContentWidth - root.commitsColFixedWidth)

    readonly property int commitsColPad         : 8

    property bool columnResizing                : false
    property real columnResizeGuideX            : -1

    onCommitsColContentWidthChanged: root.ensureColumnsFit()
    onGraphRowsChanged: root.autoFitGraphWidth()

    readonly property bool hasAnyFilter         : Filter.hasAnyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.branchFilter)

    readonly property bool canRebaseSelected    : root.selectedCommitHashes.length === 1 && !!root.selectedCommit &&
                                                  root.isCommitSelected(root.selectedCommit.hash) &&
                                                  root.canRebaseOnto(root.selectedCommit, root.branchController.getCurrentBranchName())

    /* Signals
     * ****************************************************************************************/
    signal commitClicked(string commitId)

    /* Object Properties
     * ****************************************************************************************/
    title: qsTr("Commit Graph")
    currentRepositoryName: root.appModel.currentRepository.name || ""

    /* Children
     * ****************************************************************************************/
    Shortcut {
        sequence: "Ctrl+R"
        context: Qt.WindowShortcut
        enabled: root.canRebaseSelected
        onActivated: root.executeRebase(root.selectedCommit.hash)
    }

    onIsLoadingRepoChanged: {
        if (!root.isLoadingRepo)
            root.loadingRepoVisible = false
    }

    Timer {
        interval: 250
        running: root.isLoadingRepo
        onTriggered: root.loadingRepoVisible = true
    }

    Timer {
        id: loadMoreIndicatorMinimumTimer
        interval: 600
        repeat: false

        onTriggered: {
            if (!root.isLoadingMore)
                root.loadMoreIndicatorVisible = false
        }
    }

    TextMetrics {
        id: headerColMetrics
        font.pixelSize: Style.appFont.defaultPt
        font.bold: true
    }

    TextMetrics {
        id: branchTagMetrics
        font.family: Style.fontTypes.inter
        font.weight: Font.Bold
        font.pixelSize: 11
    }

    TextMetrics {
        id: authorColMetrics
        font.pixelSize: Style.appFont.mediumPt
    }

    TextMetrics {
        id: messageColMetrics
        font.family: Style.fontTypes.inter
        font.pixelSize: Style.appFont.smallPt
    }

    TextMetrics {
        id: dateColMetrics
        font.pixelSize: Style.appFont.smallPt
    }

    Rectangle {
        id: commitGraphBody
        anchors.fill: parent
        color: Style.colors.primaryBackground

        // Full-height guide while a column divider is dragged
        Rectangle {
            visible: root.columnResizing && root.columnResizeGuideX >= 0
            x: root.columnResizeGuideX - 1
            width: 2
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            z: 200
            color: Style.colors.accent
            opacity: 0.55
        }

        GuideHoverTrigger {
            guideController: root.guideController
            guideId: "commit_context_menu_tutorial"
            guideName: "Commit Context Menu"
            guideIcon: Style.icons.ellipsisVertical
            guidePage: "graph"
            stepsFactory: function() {
                return [
                    {
                        targetProvider: function() { return commitsListView },
                        icon: Style.icons.ellipsisVertical,
                        title: "Right-Click for Actions",
                        description: "Right-click any commit to open a context menu — checkout, cherry-pick, create a branch or tag, rebase, push, and more. The available actions depend on the commit you click."
                    }
                ]
            }
        }

        EmptyStateView {
            title: "no commit to show"
            details: root.emptyStateDetailsText()
            visible: !root.isLoadingRepo && (!root.commits || root.commits.length === 0)
        }

        Loader {
            anchors.fill: parent
            z: 100
            active: root.loadingRepoVisible || opacity > 0
            opacity: root.loadingRepoVisible ? 1 : 0

            Behavior on opacity {
                NumberAnimation {
                    duration: Style.motionMedium
                    easing.type: Easing.OutCubic
                }
            }

            sourceComponent: BusyWaiter {
                message: qsTr("Loading repository")

                MouseArea {
                    anchors.fill: parent
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: (commits && commits.length > 0) ? 30 : 0
                visible: commits && commits.length > 0
                color: Style.colors.primaryBackground

                RowLayout {
                    anchors.fill: parent
                    spacing: 0

                    ResizableColumnHeader {
                        id: graphColHeader
                        Layout.preferredWidth: root.commitsColGraphWidth
                        label: "Graph"
                        contentPadding: root.commitsColPad
                        property real messageStart: 0
                        onResizeStarted: {
                            messageStart = root.commitsColMessageWidth
                            root.beginColumnResize(graphColHeader)
                        }
                        onResized: function(delta, startWidth) {
                            root.graphWidthUserAdjusted = true
                            root.commitsColGraphWidth = root.clampedFlexResize(
                                        startWidth, delta,
                                        root.minColGraphWidth,
                                        messageStart - root.minColMessageWidth)
                            root.updateColumnResizeGuide(graphColHeader)
                        }
                        onResizeFinished: root.endColumnResize()
                        onAutoFitRequested: root.autoFitGraphColumn()
                    }

                    ResizableColumnHeader {
                        id: branchColHeader
                        Layout.preferredWidth: root.commitsColBranchTagWidth
                        label: "Branch/Tag"
                        contentPadding: root.commitsColPad
                        property real messageStart: 0
                        onResizeStarted: {
                            messageStart = root.commitsColMessageWidth
                            root.beginColumnResize(branchColHeader)
                        }
                        onResized: function(delta, startWidth) {
                            root.commitsColBranchTagWidth = root.clampedFlexResize(
                                        startWidth, delta,
                                        root.minColBranchTagWidth,
                                        messageStart - root.minColMessageWidth)
                            root.updateColumnResizeGuide(branchColHeader)
                        }
                        onResizeFinished: root.endColumnResize()
                        onAutoFitRequested: root.autoFitBranchTagColumn()
                    }

                    ResizableColumnHeader {
                        id: messageColHeader
                        Layout.preferredWidth: root.minColMessageWidth
                        Layout.minimumWidth: root.minColMessageWidth
                        fillWidth: true
                        label: "Message"
                        contentPadding: root.commitsColPad
                        property real neighborStart: 0
                        onResizeStarted: {
                            neighborStart = root.commitsColAuthorWidth
                            root.beginColumnResize(messageColHeader)
                        }
                        onResized: function(delta, startWidth) {
                            // Message is the flex column; dragging its right edge trades with Author.
                            root.commitsColAuthorWidth = root.clampedPairResize(
                                        neighborStart, -delta,
                                        root.minColAuthorWidth,
                                        startWidth - root.minColMessageWidth)
                            root.updateColumnResizeGuide(messageColHeader)
                        }
                        onResizeFinished: root.endColumnResize()
                        onAutoFitRequested: root.autoFitMessageColumn()
                    }

                    ResizableColumnHeader {
                        id: authorColHeader
                        Layout.preferredWidth: root.commitsColAuthorWidth
                        label: "Author"
                        contentPadding: root.commitsColPad
                        property real neighborStart: 0
                        onResizeStarted: {
                            neighborStart = root.commitsColDateWidth
                            root.beginColumnResize(authorColHeader)
                        }
                        onResized: function(delta, startWidth) {
                            var pair = root.clampedTradeResize(
                                        startWidth, neighborStart, delta,
                                        root.minColAuthorWidth, root.minColDateWidth)
                            root.commitsColAuthorWidth = pair.left
                            root.commitsColDateWidth = pair.right
                            root.updateColumnResizeGuide(authorColHeader)
                        }
                        onResizeFinished: root.endColumnResize()
                        onAutoFitRequested: root.autoFitAuthorColumn()
                    }

                    ResizableColumnHeader {
                        Layout.preferredWidth: root.commitsColDateWidth
                        label: "Date"
                        contentPadding: root.commitsColPad
                        resizable: false
                    }
                }
            }

            RowLayout {
                id: commitViewsLayout

                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                readonly property bool canScroll: commitsListView.contentHeight > commitsListView.height + 0.5

                ListView {
                    id: commitsListView

                    Layout.fillWidth    : true
                    Layout.fillHeight   : true
                    Layout.minimumWidth : 100

                    model   : root.commits
                    clip    : true
                    interactive: commitViewsLayout.canScroll && !scrollRestoreAnimation.running

                    cacheBuffer: 400

                    //! The arrow keys do what the header's up / down buttons do, using the current navigation rule.
                    keyNavigationEnabled: false

                    Keys.onUpPressed: function(event) {
                        event.accepted = true
                        root.selectNext()
                    }

                    Keys.onDownPressed: function(event) {
                        event.accepted = true
                        root.selectPrevious()
                    }

                    onMovementStarted: {
                        commitFocusAnimation.stop()
                        if (!scrollRestoreAnimation.running) {
                            root.cancelPendingScrollRestore(commitsListView)
                        }
                    }

                    onMovementEnded: {
                        root.rememberScrollPosition(commitsListView)
                        root.runDeferredReload()
                    }

                    onContentHeightChanged: root.scheduleScrollRestore()

                    onInteractiveChanged: {
                        if (!interactive && !commitViewsLayout.canScroll && !root.isLoadingMore) {
                            cancelFlick()
                            contentY = originY
                        }
                    }

                    onContentYChanged: {

                        // Infinite scroll trigger
                        if (!root.suppressContentYTracking
                                && root.pendingRestoreContentY < 0
                                && !root.isLoadingMore
                                && root.hasMoreCommits) {
                            var remaining = commitsListView.contentHeight - (commitsListView.contentY + commitsListView.height)
                            if (remaining < 300) {
                                root.loadMoreCommits()
                            }
                        }
                    }

                    delegate: CommitRow {
                        required property var modelData
                        required property int index

                        width           : ListView.view.width
                        implicitHeight  : root.commitItemHeight + root.commitItemSpacing * 2

                        commitData      : modelData
                        graphRow        : root.graphRows[index] ?? null
                        rowIndex        : index
                        parentRoot      : root.activeItem
                        laneColor       : root.laneColor(modelData)

                        selected        : root.isCommitSelected(modelData.hash)
                        isHead          : modelData.hash === root.headHash
                        isStash         : modelData.isStash === true
                        showAvatar      : root.appModel?.appSettings?.generalSettings?.showAvatar ?? true

                        columnSpacing   : root.columnSpacing
                        nodeSize        : root.commitItemHeight
                        graphWidth      : root.commitsColGraphWidth
                        refsWidth       : root.commitsColBranchTagWidth
                        messageWidth    : root.commitsColMessageWidth
                        authorWidth     : root.commitsColAuthorWidth
                        dateWidth       : root.commitsColDateWidth

                        onItemClicked: function(button, modifiers, idx, mouseX, mouseY) {
                            root.handleItemClick(modelData, button, modifiers, idx, mouseX, mouseY)
                        }

                        onItemDoubleClicked: function(button, modifiers, idx) {
                            root.handleItemDoubleClick(modelData, button, modifiers, idx)
                        }

                        onResetHeadOne: {
                            root.executeResetHead("HEAD~1", ResetController.ResetMode.Mixed)
                        }
                    }
                }

                NumberAnimation {
                    id: commitFocusAnimation
                    target: commitsListView
                    property: "contentY"
                    duration: Style.motionMedium
                    easing.type: Easing.OutCubic

                    onStopped: root.rememberScrollPosition(commitsListView)
                }

                NumberAnimation {
                    id: scrollRestoreAnimation
                    target: commitsListView
                    property: "contentY"
                    duration: 200
                    easing.type: Easing.InOutCubic

                    onStopped: root.finishScrollRestore()
                }
            }
        }

        BusyWaiter {
            id: loadMoreIndicator

            anchors {
                fill: undefined
                horizontalCenter: parent.horizontalCenter
                verticalCenter: parent.verticalCenter
            }

            width: 260
            height: 170
            radius: 8
            color: Style.colors.headerButtonBackground
            border.width: 1
            border.color: Style.colors.headerButtonBorder
            z: 100
            message: qsTr("Loading more commits")
            running: root.loadMoreIndicatorVisible
            opacity: root.loadMoreIndicatorVisible ? 1 : 0
            visible: opacity > 0

            Behavior on opacity {
                NumberAnimation {
                    duration: Style.motionMedium
                    easing.type: Easing.OutCubic
                }
            }
        }
    }

    ContextMenu {
        id: contextMenu
        width: 250
        parent : root.activeItem
    }


    Connections {
        target: Style
        function onCurrentThemeChanged() {
            root.rebuildGraphRows()
        }
    }

    Connections {
        target: root.repositoryController
        function onRepositorySelected() {
            root.resetFilters()
            root.clearForRepositorySwitch()
            root.reloadAll(false)
        }
    }

    Connections {
        target: root.addBranchPopup

        function onBranchCreatedSuccessfully() {
            root.selectedCommit         = null
            root.selectedCommitHashes   = []
            root.lastSelectedIndex      = -1
        }
    }

    Connections {
        target: root.remoteOperationsSession

        //! Remote tags were listed, pushed or deleted: relabel the commits (recompiles every ref)
        function onRemoteTagsChanged() {
            root.refreshStashNodes()
        }
    }

    Connections {
        target: root.addTagPopup
        function onTagCreatedSuccessfully() {
            root.selectedCommit = null
        }
    }

    Connections {
        target: root.appModel?.appSettings?.generalSettings ?? null
        function onShowStashNodesChanged() {
            root.refreshStashNodes()
        }
    }

    onRepositoryControllerChanged: root.reloadAll(false)

    onIsLoadingMoreChanged: {
        if (root.isLoadingMore) {
            root.loadMoreIndicatorVisible = true
            loadMoreIndicatorMinimumTimer.restart()
        } else if (!loadMoreIndicatorMinimumTimer.running) {
            root.loadMoreIndicatorVisible = false
        }
    }

    onStashControllerChanged: {
        if (root.allCommits.length)
            root.refreshStashNodes()
    }

    onAllCommitsChanged: {
        root.allCommitsHash = {}
        for (var i = 0; i < root.allCommits.length; i++) {
            var c = root.allCommits[i]
            if (c && c.hash) root.allCommitsHash[c.hash] = c.hash
        }
    }

    ConflictPopup {
        id: mergeConflictPopup
        hostItem                : root.activeItem
        currentOperation        : ConflictPopup.OperationType.Merge
        mergeController         : root.mergeController
        conflictController      : root.conflictController
        notificationController  : root.notificationController
        statusController        : root.statusController
        commitController        : root.commitController
        guideController         : root.guideController
        textDirectionController : root.textDirectionController
        identityGuard           : root.identityGuard
        pluginManager           : root.pluginController?.pluginManager ?? null
        // onOperationCompleted    : reloadAll()        //TODO
    }

    MergeMethodPopup { id: mergeMethodPopup }

    ConfirmCommandDialog {
        id: confirmCommandDialog

        onConfirmed: (context) => root.performResetHead(context.commitHash, context.mode)
    }

    Connections {
        target: mergeMethodPopup

        function onAccepted(noFF, deleteBranch, pushRemote) {
            if (root.pendingMergeSource === "")
                return

            let source = root.pendingMergeSource
            root.pendingMergeSource = ""
            root.performMerge(source, noFF, deleteBranch, pushRemote)
        }

        function onClosed() {
            root.pendingMergeSource = ""
        }
    }

    ConflictPopup {
        id: cherryPickConflictPopup
        hostItem                : root.activeItem
        currentOperation        : ConflictPopup.OperationType.CherryPick
        cherryPickController    : root.cherryPickController
        conflictController      : root.conflictController
        notificationController  : root.notificationController
        statusController        : root.statusController
        commitController        : root.commitController
        guideController         : root.guideController
        textDirectionController : root.textDirectionController
        identityGuard           : root.identityGuard
        pluginManager           : root.pluginController?.pluginManager ?? null
        // onOperationCompleted    : reloadAll()        //TODO
    }

    CheckoutBranchSelectorPopup {
        id: checkoutBranchSelector
        property string commitHash: ""
        onBranchSelected: function(branchName) {
            root.handleCheckoutBranchOrCreate(branchName, checkoutBranchSelector.commitHash)
        }
    }

    CommitPlanPopup {
        id: commitPlanPopup
        hostItem: root.activeItem
        statusController: root.statusController
        commitController: root.commitController
        rebaseController: root.rebaseController
        conflictController: root.conflictController
        notificationController: root.notificationController
        layoutController: root.layoutController
        guideController: root.guideController
        textDirectionController: root.textDirectionController
        identityGuard: root.identityGuard
        pluginManager: root.pluginController?.pluginManager ?? null
        gitTree: root.gitTreeController
        repositoryPath: root.appModel?.currentRepository?.path ?? ""
        repositoryName: root.appModel?.currentRepository?.name ?? ""
    }

    CommitFileBrowserPopup {
        id: commitFileBrowserPopup
        hostItem: root.activeItem
        gitTreeController       : root.gitTreeController
        repositoryController    : root.repositoryController
        notificationController  : root.notificationController
        statusController        : root.statusController
        pluginManager           : root.pluginController?.pluginManager ?? null
    }

    /* Functions
     * ****************************************************************************************/
    //! Resize a column that steals/returns space from the flex Message column.
    //! spareRoom is how many px Message can still give up (messageWidth - minMessage).
    function clampedFlexResize(startWidth, delta, minWidth, spareRoom) {
        var maxWidth = startWidth + Math.max(0, spareRoom)
        return Math.round(Math.max(minWidth, Math.min(maxWidth, startWidth + delta)))
    }

    //! Resize one side of a pair from its own drag-start baseline (used when Message
    //! trades with Author: only Author's stored width changes; Message fills the rest).
    function clampedPairResize(startWidth, delta, minWidth, spareRoom) {
        return root.clampedFlexResize(startWidth, delta, minWidth, spareRoom)
    }

    //! Trade width between two fixed columns from both drag-start baselines.
    function clampedTradeResize(startLeft, startRight, delta, minLeft, minRight) {
        var newLeft = Math.max(minLeft, startLeft + delta)
        var newRight = startRight - (newLeft - startLeft)
        if (newRight < minRight) {
            newRight = minRight
            newLeft = startLeft + (startRight - minRight)
            if (newLeft < minLeft) {
                newLeft = minLeft
                newRight = startLeft + startRight - minLeft
            }
        }
        return { left: Math.round(newLeft), right: Math.round(newRight) }
    }

    //! Keep fixed columns from overflowing a narrow dock; Message stays at least min width.
    function ensureColumnsFit() {
        var available = root.commitsColContentWidth
        if (available <= 0)
            return

        var deficit = root.commitsColFixedWidth + root.minColMessageWidth - available
        if (deficit <= 0)
            return

        function take(propName, minWidth) {
            if (deficit <= 0)
                return
            var current = root[propName]
            var room = Math.max(0, current - minWidth)
            var cut = Math.min(room, deficit)
            if (cut > 0) {
                root[propName] = current - cut
                deficit -= cut
            }
        }

        take("commitsColDateWidth", root.minColDateWidth)
        take("commitsColAuthorWidth", root.minColAuthorWidth)
        take("commitsColBranchTagWidth", root.minColBranchTagWidth)
        take("commitsColGraphWidth", root.minColGraphWidth)
    }

    function beginColumnResize(headerItem) {
        root.columnResizing = true
        root.updateColumnResizeGuide(headerItem)
    }

    function updateColumnResizeGuide(headerItem) {
        if (!headerItem || !commitGraphBody)
            return
        root.columnResizeGuideX = headerItem.mapToItem(commitGraphBody, headerItem.width, 0).x
    }

    function endColumnResize() {
        root.columnResizing = false
        root.columnResizeGuideX = -1
    }

    function maxGraphLaneColumn() {
        var maxCol = 0
        var rows = root.graphRows || []
        for (var i = 0; i < rows.length; ++i) {
            var row = rows[i]
            if (row && row.column > maxCol)
                maxCol = row.column
        }
        return maxCol
    }

    //! Leave room for the rightmost node plus a little padding before Branch/Tag.
    function preferredGraphWidth() {
        var fitted = root.columnSpacing * (root.maxGraphLaneColumn() + 1)
                      + Math.ceil(root.commitItemHeight / 2) + 12
        headerColMetrics.text = "Graph"
        fitted = Math.max(fitted, Math.ceil(headerColMetrics.width + root.commitsColPad * 2))
        return Math.max(root.minColGraphWidth, fitted)
    }

    function autoFitGraphWidth() {
        if (root.graphWidthUserAdjusted)
            return
        root.commitsColGraphWidth = root.preferredGraphWidth()
        root.ensureColumnsFit()
    }

    function flexRoomFor(excludeProp) {
        var used = root.commitsColGraphWidth
                 + root.commitsColBranchTagWidth
                 + root.commitsColAuthorWidth
                 + root.commitsColDateWidth
                 - (root[excludeProp] || 0)
        return Math.max(root.minColMessageWidth,
                        root.commitsColContentWidth - used) - root.minColMessageWidth
    }

    function measureRefWidth(ref) {
        if (!ref)
            return 0
        branchTagMetrics.text = ref.text || ""
        var width = branchTagMetrics.width + 8
        if (ref.isTag)
            width += 14
        return Math.max(ref.isTag ? 44 : 26, width)
    }

    function preferredBranchTagWidth() {
        var maxContent = 0
        var rows = root.graphRows || []
        for (var i = 0; i < rows.length; ++i) {
            var refs = rows[i] && rows[i].refs ? rows[i].refs : []
            if (!refs.length)
                continue
            var rowWidth = 0
            for (var j = 0; j < refs.length; ++j) {
                if (j > 0)
                    rowWidth += 8
                rowWidth += root.measureRefWidth(refs[j])
            }
            if (rowWidth > maxContent)
                maxContent = rowWidth
        }

        headerColMetrics.text = "Branch/Tag"
        var fitted = Math.ceil(Math.max(maxContent, headerColMetrics.width) + root.commitsColPad * 2)
        var maxAllowed = root.minColBranchTagWidth + root.flexRoomFor("commitsColBranchTagWidth")
        return Math.round(Math.max(root.minColBranchTagWidth, Math.min(fitted, maxAllowed, 420)))
    }

    function preferredAuthorWidth() {
        var maxContent = 0
        var items = root.commits || []
        for (var i = 0; i < items.length; ++i) {
            authorColMetrics.text = items[i] && items[i].author ? items[i].author : ""
            if (authorColMetrics.width > maxContent)
                maxContent = authorColMetrics.width
        }
        headerColMetrics.text = "Author"
        var fitted = Math.ceil(Math.max(maxContent, headerColMetrics.width) + root.commitsColPad * 2)
        var pairBudget = root.commitsColAuthorWidth + root.commitsColDateWidth - root.minColDateWidth
        return Math.round(Math.max(root.minColAuthorWidth, Math.min(fitted, pairBudget, 280)))
    }

    function preferredDateWidth() {
        var maxContent = 0
        var items = root.commits || []
        for (var i = 0; i < items.length; ++i) {
            if (!items[i] || items[i].authorDate === undefined || items[i].authorDate === null)
                continue
            dateColMetrics.text = GraphUtils.formatDate(items[i].authorDate) + " "
                                  + GraphUtils.formatTime(items[i].authorDate)
            if (dateColMetrics.width > maxContent)
                maxContent = dateColMetrics.width
        }
        headerColMetrics.text = "Date"
        var fitted = Math.ceil(Math.max(maxContent, headerColMetrics.width) + root.commitsColPad * 2)
        return Math.round(Math.max(root.minColDateWidth, Math.min(fitted, 200)))
    }

    function preferredMessageWidth() {
        var maxContent = 0
        var items = root.commits || []
        for (var i = 0; i < items.length; ++i) {
            messageColMetrics.text = items[i] && items[i].summary ? items[i].summary : ""
            if (messageColMetrics.width > maxContent)
                maxContent = messageColMetrics.width
        }
        // color bar + margins roughly match the row chrome
        var fitted = Math.ceil(maxContent + root.commitsColPad + 3 + 6 + 8)
        headerColMetrics.text = "Message"
        fitted = Math.max(fitted, Math.ceil(headerColMetrics.width + root.commitsColPad * 2))
        return Math.max(root.minColMessageWidth, fitted)
    }

    function autoFitGraphColumn() {
        root.graphWidthUserAdjusted = false
        root.commitsColGraphWidth = root.preferredGraphWidth()
        root.ensureColumnsFit()
    }

    function autoFitBranchTagColumn() {
        root.commitsColBranchTagWidth = root.preferredBranchTagWidth()
        root.ensureColumnsFit()
    }

    function autoFitMessageColumn() {
        // Excel fits the column left of the divider: grow/shrink Author so Message matches content.
        var idealMessage = root.preferredMessageWidth()
        var fixedWithoutAuthor = root.commitsColGraphWidth
                               + root.commitsColBranchTagWidth
                               + root.commitsColDateWidth
        var maxMessage = Math.max(root.minColMessageWidth,
                                  root.commitsColContentWidth - fixedWithoutAuthor - root.minColAuthorWidth)
        var targetMessage = Math.min(idealMessage, maxMessage)
        root.commitsColAuthorWidth = Math.round(Math.max(
                    root.minColAuthorWidth,
                    root.commitsColContentWidth - fixedWithoutAuthor - targetMessage))
        root.ensureColumnsFit()
    }

    function autoFitAuthorColumn() {
        var fittedAuthor = root.preferredAuthorWidth()
        var fittedDate = root.preferredDateWidth()
        var pairTotal = root.commitsColAuthorWidth + root.commitsColDateWidth
        // Keep the Author|Date pair budget stable; prefer content-fit author then give rest to date.
        var author = Math.min(fittedAuthor, pairTotal - root.minColDateWidth)
        var date = Math.max(root.minColDateWidth, pairTotal - author)
        if (date > fittedDate && author < fittedAuthor) {
            date = Math.max(root.minColDateWidth, Math.min(fittedDate, pairTotal - root.minColAuthorWidth))
            author = pairTotal - date
        }
        root.commitsColAuthorWidth = Math.round(author)
        root.commitsColDateWidth = Math.round(date)
        root.ensureColumnsFit()
    }

    function emptyStateDetailsText() {
        if (!root.allCommits || root.allCommits.length === 0)
            return "This repository has no commits."

        // 2) Commits exist, but filter/search returned no matches
        if (!root.hasAnyFilter)
            return "No commits to show."

        var parts = []

        var needle = (root.filterText || "").trim()
        if (needle.length > 0) {
            var scope = (root.navigationRule === "Author") ? "author" : "message"
            parts.push(scope + " contains '" + needle + "'")
        }

        var start = (root.filterStartDate || "").trim()
        var end = (root.filterEndDate || "").trim()
        if (start.length > 0 || end.length > 0) {
            if (start.length > 0 && end.length > 0)
                parts.push("date between " + start + " and " + end)
            else if (start.length > 0)
                parts.push("date from " + start)
            else
                parts.push("date until " + end)
        }

        var branch = (root.branchFilter || "").trim()
        if (branch.length > 0)
            parts.push("branch is '" + branch + "'")

        if (parts.length === 0)
            return "No commits match your filter."

        return "No commits match: " + parts.join(", ")
    }

    function clearGraphCaches() {
        GraphUtils.clearBranchColorCache()
        GraphUtils.clearTagColorCache()
    }

    function layoutCommits(items) {
        return GraphLayout.calculateDAGPositions(items, root.columnSpacing, root.commitItemHeight, root.commitItemSpacing)
    }

    function scrollOffset(view) {
        if (!view)
            return 0

        return Math.max(0, view.contentY - view.originY)
    }

    function rememberScrollPosition(view) {
        if (root.suppressContentYTracking || root.pendingRestoreContentY >= 0)
            return

        root.lastContentY = scrollOffset(view)
    }

    function captureScrollPositionForReload() {
        if (root.pendingRestoreContentY >= 0)
            return

        root.lastContentY = scrollOffset(commitsListView)
        root.pendingRestoreContentY = root.lastContentY
    }

    function cancelPendingScrollRestore(view) {
        root.pendingRestoreContentY = -1
        root.restoreDestinationY = -1
        scrollRestoreAnimation.stop()
        root.rememberScrollPosition(view)
    }

    function resetScrollPosition() {
        root.pendingRestoreContentY = -1
        root.restoreDestinationY = -1
        root.lastContentY = 0
        scrollRestoreAnimation.stop()

        root.suppressContentYTracking = true
        if (commitsListView) {
            commitsListView.cancelFlick()
            commitsListView.contentY = commitsListView.originY
        }
        root.suppressContentYTracking = false
    }

    function scheduleScrollRestore() {
        if (root.pendingRestoreContentY < 0 || root.scrollRestoreScheduled)
            return

        root.scrollRestoreScheduled = true
        Qt.callLater(function() {
            root.scrollRestoreScheduled = false
            root.restoreScrollPosition()
        })
    }

    function restoreScrollPosition() {
        if (root.pendingRestoreContentY < 0 || !commitsListView)
            return

        if (scrollRestoreAnimation.running)
            return

        var maximumOffset = Math.max(0, commitsListView.contentHeight - commitsListView.height)

        if (maximumOffset + 0.5 < root.pendingRestoreContentY && root.hasMoreCommits) {
            if (!root.isLoadingMore)
                root.loadMoreCommits()
            return
        }

        root.restoreDestinationY = Math.min(root.pendingRestoreContentY, maximumOffset)
        var destinationContentY = commitsListView.originY + root.restoreDestinationY
        var distance = Math.abs(destinationContentY - commitsListView.contentY)

        if (distance < 0.5) {
            root.finishScrollRestore()
            return
        }

        scrollRestoreAnimation.from = commitsListView.contentY
        scrollRestoreAnimation.to = destinationContentY
        scrollRestoreAnimation.restart()
    }

    function finishScrollRestore() {
        if (root.pendingRestoreContentY < 0 || root.restoreDestinationY < 0)
            return

        var currentOffset = scrollOffset(commitsListView)
        if (Math.abs(currentOffset - root.restoreDestinationY) >= 0.5)
            return

        root.lastContentY = root.restoreDestinationY
        root.pendingRestoreContentY = -1
        root.restoreDestinationY = -1
    }

    function applyFilter(text, startDate, endDate, modes) {
        if (text !== undefined)
            root.filterText = text

        if (startDate !== undefined)
            root.filterStartDate = startDate

        if (endDate !== undefined)
            root.filterEndDate = endDate

        if (modes !== undefined)
            root.filterMode = modes

        var result = Filter.applyFilter(
            root.allCommits,
            root.filterText,
            root.filterStartDate,
            root.filterEndDate,
            root.filterMode,
            root.selectedCommitHashes,
            root.branchFilter,
            root.branchFilterHeadHash
        )

        loadData(result.filtered)
        root.selectedCommitHashes = result.stillSelected
        if (!result.stillSelected.length) {
            root.selectedCommit = null
            root.lastSelectedIndex = -1
        }

        if (Filter.hasAnyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.branchFilter)) {
            ensureMinimumResults()
        }
    }

    function loadData(items) {
        var positions = layoutCommits(items)
        root.commitPositions = positions
        root.commits = items.slice(0)
        root.rebuildGraphRows()
        root.scheduleScrollRestore()
    }

    function update() {
        root.rebuildGraphRows()
    }

    function laneColor(commitData) {
        if (commitData && commitData.isUncommitted) {
            return Style.colors.graphUncommittedColor
        }

        return GraphUtils.getCategoryColor(commitData && commitData.colorKey ? commitData.colorKey : "main")
    }

    function rebuildGraphRows() {
        for (let i = 0; i < root.commits.length; i++) {
            root.laneColor(root.commits[i])
        }

        root.graphRows = Routing.buildRows(root.commits, root.commitPositions, {
            columnSpacing: root.columnSpacing,
            itemHeight: root.commitItemHeight,
            itemSpacing: root.commitItemSpacing
        }, {
            commitColor: root.laneColor
        })
    }

    function runDeferredReload() {
        if (!root.deferredReload)
            return

        let request = root.deferredReload
        root.deferredReload = null
        root.reloadAll(request.preserveScrollPosition)
    }

    function clearForRepositorySwitch() {
        root.reloadToken++
        root.deferredReload = null

        if(commitsListView) {
            commitsListView.cancelFlick()
        }

        root.clearGraphData()
        root.isLoadingRepo = true
    }

    function clearGraphData() {
        root.allCommits             = []
        root.commitPositions        = ({})
        root.commits                = []
        root.graphRows              = []
        root.headHash               = ""
        root.commitsOffset          = 0
        root.hasMoreCommits         = true
        root.selectedCommit         = null
        root.selectedCommitHashes   = []
        root.lastSelectedIndex      = -1
    }

    function reloadAll(preserveScrollPosition) {
        if(!root.appModel || !root.appModel.currentRepository) {
            root.isLoadingRepo = false
            return
        }

        if(!root.statusController || !root.commitController) {
            root.isLoadingRepo = false
            return
        }

        if(preserveScrollPosition === false || root.allCommits.length === 0) {
            root.isLoadingRepo = true
        }

        if (commitsListView && (commitsListView.moving || commitsListView.dragging)) {
            root.deferredReload = { preserveScrollPosition: preserveScrollPosition }
            return
        }

        if (preserveScrollPosition === undefined || preserveScrollPosition)
            root.captureScrollPositionForReload()
        else
            root.resetScrollPosition()

        clearGraphCaches()
        root.commitsOffset  = 0
        root.hasMoreCommits = true
        root.isLoadingMore  = false

        var token = ++root.reloadToken

        AsyncGit.call(root.statusController, "getHeadHash", [],
            function (headHash) {
                if (token !== root.reloadToken) return
                root.headHash = headHash || ""
                root.reloadFetchCommits(token)
            },
            function () {
                if (token !== root.reloadToken) return
                root.headHash = ""
                root.reloadFetchCommits(token)
            })
    }

    function reloadFetchCommits(token) {
        AsyncGit.call(root.commitController, "getCommits", [root.pageSize, 0],
            function (commitRes) {
                if(token !== root.reloadToken) {
                    return
                }

                if(!commitRes || !commitRes.success || !commitRes.data) {
                    root.clearGraphData()
                    root.isLoadingRepo = false
                    return
                }

                root.reloadFetchBranches(token, commitRes.data)
            },
            function () {
                if(token !== root.reloadToken) {
                    return
                }

                root.clearGraphData()
                root.isLoadingRepo = false
            })
    }

    function reloadFetchBranches(token, page) {
        if (!root.branchController) {
            root.reloadFetchTags(token, page, [])
            return
        }

        AsyncGit.call(root.branchController, "getBranches", [],
            function (branches) {
                if (token !== root.reloadToken) return

                // Reuse the list we just fetched instead of asking for the branches again.
                root.branchFilterHeadHash = root.branchHeadHashFrom(branches, root.branchFilter)
                root.reloadFetchTags(token, page, branches || [])
            },
            function () {
                if (token !== root.reloadToken) return
                root.reloadFetchTags(token, page, [])
            })
    }

    function reloadFetchTags(token, page, branches) {
        if (!root.tagController) {
            root.reloadFetchStashes(token, page, branches, [])
            return
        }

        AsyncGit.call(root.tagController, "list", [],
            function (tagRes) {
                if (token !== root.reloadToken) return
                root.reloadFetchStashes(token, page, branches,
                                        root.withRemoteOnlyTags((tagRes && tagRes.success && tagRes.data) ? tagRes.data : []))
            },
            function () {
                if (token !== root.reloadToken) return
                root.reloadFetchStashes(token, page, branches, root.withRemoteOnlyTags([]))
            })
    }

    function reloadFetchStashes(token, page, branches, tags) {
        if (!root.stashController) {
            root.reloadPaintGraph(token, page, branches, tags, [])
            return
        }

        AsyncGit.call(root.stashController, "list", [],
            function (stashRes) {
                if (token !== root.reloadToken) return
                root.reloadPaintGraph(token, page, branches, tags,
                                      (stashRes && stashRes.success && stashRes.data) ? stashRes.data : [])
            },
            function () {
                if (token !== root.reloadToken) return
                root.reloadPaintGraph(token, page, branches, tags, [])
            })
    }

    //! Everything the graph itself needs is in hand — paint it, then go and get status().
    function reloadPaintGraph(token, page, branches, tags, stashes) {
        var compiled = DataLoader.compileGraphCommits(
            page,
            branches,
            stashes,
            tags,
            root.appModel && root.appModel.appSettings ? root.appModel.appSettings.generalSettings : null,
            page.length !== root.pageSize)

        root.commitsOffset  = page.length
        root.hasMoreCommits = (page.length === root.pageSize)

        let previousUncommitted = root.allCommits.filter(function (c) { return c.isUncommitted })
        root.allCommits = previousUncommitted.concat(compiled)
        root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
        root.isLoadingRepo = false

        root.reloadFetchStatus(token)
    }

    //! The slow one, on purpose last: the graph is already on screen by the time this runs.
    function reloadFetchStatus(token) {
        AsyncGit.call(root.statusController, "status", [],
            function (statusRes) {
                if (token !== root.reloadToken) return

                var uncommitted = DataLoader.createUncommittedNode(
                    (statusRes && statusRes.success) ? statusRes.data : null, root.headHash)
                let rest = root.allCommits.filter(function (c) { return !c.isUncommitted })
                let hadUncommitted = rest.length !== root.allCommits.length
                if (!uncommitted && !hadUncommitted)
                    return

                if (uncommitted)
                    rest.unshift(uncommitted)
                root.allCommits = rest

                root.captureScrollPositionForReload()

                root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
            })
    }

    /*!
     * Ensures that filtered results meet minimum threshold by loading more pages if needed.
     * Automatically loads additional pages until we have at least pageSize results or no more commits.
     */
    function ensureMinimumResults() {
        if (!Filter.hasAnyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.branchFilter))
            return

        if ((root.commits ? root.commits.length : 0) >= pageSize)
            return

        if (!hasMoreCommits || isLoadingMore)
            return

        loadMoreCommits()
    }

    /*!
     * Loads additional commits specifically for filter scenarios.
     * Continues loading until filtered results reach pageSize or no more commits available.
     */
    function loadMoreCommits() {
        if (isLoadingMore || !hasMoreCommits)
            return

        var currentContentY = commitsListView ? commitsListView.contentY : 0
        isLoadingMore = true

        var commitRes = root.commitController.getCommits(pageSize, commitsOffset)
        if (!commitRes.success || !commitRes.data) {
            isLoadingMore = false
            return
        }

        var page = commitRes.data
        if (!page.length) {
            hasMoreCommits = false
            isLoadingMore = false
            root.scheduleScrollRestore()
            return
        }

        var placedStashes = {}
        root.allCommits.forEach(function(c) {
            if (c.isStash) {
                placedStashes[c.hash] = true
            }
        })

        var compiled = compilePage(page, page.length !== pageSize).filter(function(c) {
            return !placedStashes[c.hash]
        })
        root.allCommits = root.allCommits.concat(compiled)

        commitsOffset += page.length
        hasMoreCommits = (page.length === pageSize)

        root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
        if (commitsListView) commitsListView.contentY = currentContentY

        isLoadingMore = false

        if (root.hasAnyFilter
                && (root.commits ? root.commits.length : 0) < root.pageSize
                && root.hasMoreCommits) {
            Qt.callLater(root.ensureMinimumResults)
        }
    }

    function compilePage(page, appendOrphanStashes) {
        return DataLoader.compileGraphCommits(
            page,
            root.branchController ? root.branchController.getBranches() : [],
            getStashes(),
            getTags(),
            root.appModel && root.appModel.appSettings ? root.appModel.appSettings.generalSettings : null,
            appendOrphanStashes
        )
    }

    /**
     * Refreshes stash nodes in the existing commit list without re-fetching all commits.
     * Called when stashController becomes available after the initial load, or when
     * stashes change (save/pop/drop).
     */
    function refreshStashNodes() {
        if (!root.allCommits.length)
            return

        var baseCommits = root.allCommits.filter(function(c) { return !c.isStash })
        root.allCommits = DataLoader.compileGraphCommits(
            baseCommits,
            root.branchController ? root.branchController.getBranches() : [],
            getStashes(),
            getTags(),
            root.appModel && root.appModel.appSettings ? root.appModel.appSettings.generalSettings : null,
            !root.hasMoreCommits
        )

        root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
    }

    function getTags() {
        if (!root.tagController)
            return
        var tagRes = root.tagController.list()
        return root.withRemoteOnlyTags(tagRes.success && tagRes.data ? tagRes.data : [])
    }

    //! \a localTags plus the remote's tags that are not here, so a tag deleted only locally keeps
    //! its label until it is deleted from the remote too.
    function withRemoteOnlyTags(localTags) {
        var remoteTags = root.remoteOperationsSession ? root.remoteOperationsSession.remoteTags : []
        if (!remoteTags.length)
            return localTags

        var localNames = new Set(localTags.map(function (tag) { return tag.name }))
        return localTags.concat(remoteTags.filter(function (tag) {
            return tag.commitId && !localNames.has(tag.name)
        }))
    }

    function getStashes() {
        if (!root.stashController)
            return
        var stashRes = root.stashController.list()
        if (!stashRes.success || !stashRes.data)
            return []

        return stashRes.data
    }

    function isCommitSelected(hash) {
        return root.selectedCommitHashes && root.selectedCommitHashes.indexOf(hash) !== -1
    }

    function setSingleSelection(commitData, index) {
        root.selectedCommitHashes = [commitData.hash]
        root.lastSelectedIndex = index
    }

    function focusCommitIndex(index) {
        if (!commitsListView || index < 0 || index >= commitsListView.count)
            return

        var rowHeight = root.commitItemHeight + root.commitItemSpacing * 2
        var rowTop = index * rowHeight
        var rowBottom = rowTop + rowHeight

        if (rowTop >= commitsListView.contentY
                && rowBottom <= commitsListView.contentY + commitsListView.height)
            return

        var maxContentY = Math.max(0, commitsListView.contentHeight - commitsListView.height)
        var targetY = index * rowHeight - (commitsListView.height - rowHeight) * 0.5
        targetY = Math.max(0, Math.min(maxContentY, targetY))

        if (!Style.motionEnabled) {
            commitsListView.contentY = targetY
            return
        }

        commitFocusAnimation.stop()
        commitFocusAnimation.from = commitsListView.contentY
        commitFocusAnimation.to = targetY
        commitFocusAnimation.restart()
    }

    function selectedCommitsInOrder() {
        var selected = []
        if (!root.commits || !root.selectedCommitHashes) return selected
        for (var i = root.commits.length - 1; i >= 0; i--) {
            var c = root.commits[i]
            if (c && c.hash && isCommitSelected(c.hash)) selected.push(c)
        }
        return selected
    }

    function handleItemClick(data, button, modifiers, idx, mouseX, mouseY) {
        if (!data)
            return

        commitsListView.forceActiveFocus()
        root.selectedCommit = data
        root.commitClicked(data.isUncommitted ? "__uncommitted__" : data.hash)

        if (button === Qt.RightButton) {
            if (data.isUncommitted){
                root.selectedCommit = data;
                root.commitClicked("__uncommitted__");
                return;
            }

            if (!isCommitSelected(data.hash))
                setSingleSelection(data, idx)

            var state = getMenuState(data)
            var pluginItems = root.pluginController?.pluginManager
                ? root.pluginController.pluginManager.pluginContextMenuItems(
                      "commit", { hash: state.fullHash, branch: state.currentBranch })
                : []
            var rawMenu = MenuBuilder.buildMenu(state, pluginItems)

            contextMenu.menuModel = buildContextMenuModel(rawMenu)

            contextMenu.x = mouseX
            contextMenu.y = mouseY
            contextMenu.open()
            return
        }

        if (data.isUncommitted) return
        var selection = Navigation.applySelection(data, idx, modifiers, root.selectedCommitHashes, root.lastSelectedIndex, root.commits)
        if (selection) {
            root.selectedCommitHashes = selection.hashes
            root.lastSelectedIndex = selection.lastIndex
            root.focusCommitIndex(idx)
        }
    }

    function getMenuState(commitData) {
        var shortHash       = commitData.shortHash || commitData.hash.substring(0, 7)
        var isHead          = commitData.hash === root.headHash
        var currentBranch   = root.branchController.getCurrentBranchName()
        var selected        = selectedCommitsInOrder()

        var branchesHere    = root.branchController.getBranches()
                                  .filter(function(b) { return b.isLocal && b.targetHash === commitData.hash })
        var localBranches   = branchesHere.map(function(b) { return b.name })

        var session         = root.remoteOperationsSession
        var unpublished     = (session && session.hasRemotes)
                                  ? branchesHere.filter(function(b) {
                                        return b.name !== currentBranch
                                               && !(b.upstreamRemote && session.remoteNamed(b.upstreamRemote))
                                    }).map(function(b) { return b.name })
                                  : []

        //! A branch pointing at HEAD is already merged, and a detached HEAD has no branch to merge into.
        var mergeable       = (currentBranch && !isHead)
                                  ? localBranches.filter(function(b) { return b !== currentBranch })
                                  : []

        return {
            currentBranch       : currentBranch,
            isHead              : isHead,
            shortHash           : shortHash,
            fullHash            : commitData.hash,
            commitMessage       : commitData.message || "",
            commitDate          : commitData.authorDate || "",

            localBranches       : localBranches,
            pushEnabled         : isHead && (root.remoteOperationsSession?.canPush ?? false),
            pushPublishes       : isHead && (root.remoteOperationsSession?.publishes ?? false),
            unpublishedBranches : unpublished,
            publishEnabled      : !(root.remoteOperationsSession?.pushBusy ?? false),
            isStash             : commitData.isStash || false,
            canCherryPick       : root.canCherryPick(commitData),
            canRebase           : root.canRebaseOnto(commitData, currentBranch),
            numSelected         : selected.length,
            cherryPickEnabled   : selected.every(function(c) { return root.canCherryPick(c) }),
            hasMergeableBranches: mergeable.length > 0,
            mergeableBranches   : mergeable
        }
    }

    function selectedCommitHashesInOrder() {
        var selected = selectedCommitsInOrder()
        var hashes = []
        for (var i = 0; i < selected.length; i++) hashes.push(selected[i].hash)
        return hashes
    }

    function canCherryPick(commitData) {
        return !!commitData && !commitData.isStash && !commitData.isUncommitted
               && commitData.hash !== root.headHash
    }

    function canRebaseOnto(commitData, currentBranch) {
        return !!currentBranch && !!commitData && !commitData.isStash && !commitData.isUncommitted
               && commitData.hash !== root.headHash
    }

    function buildContextMenuModel(raw) {
        return raw.map(function(item) {

            if (item.separator)
                return { separator: true }

            var result = {
                text    : item.text,
                icon    : resolveMenuIcon(item.icon),
                enabled : item.enabled !== false,
                hasCheckBox: item.hasCheckBox,
                checkBoxText: item.checkBoxText,
                shortcut: item.shortcut
            }

            if (item.subItems) {
                result.subItems = buildContextMenuModel(item.subItems)
            } else {
                result.action = function(checked) {
                    root.executeMenuAction(item, checked)
                }
            }

            return result
        })
    }

    function resolveMenuIcon(iconName) {
        return Style.icons[iconName]
    }

    function executeMenuAction(item, checked) {
        switch (item.action) {

        case "checkoutBranch":
            executeCheckoutBranch(item.payload.branch)
            break

        case "checkoutCommit":
            executeCheckoutCommit(item.payload.hash)
            break

        case "push":
            executePush(item.payload.branch, checked)
            break

        case "publishBranch":
            root.remoteOperationsSession?.publishBranch(item.payload.branch, "", root.activeItem)
            break

        case "newBranch":
            executeNewBranch(item.payload.hash)
            break

        case "newTag":
            executeNewTag(item.payload.hash)
            break

        case "browseFiles":
            browseFilesRequested(item.payload.hash, item.payload.message, item.payload.date)
            break

        case "mergeBranch":
            executeMergeBranch(item.payload.source, item.payload.target)
            break

        case "rebase":
            executeRebase(item.payload.hash)
            break
        case "cherryPickSelected":
            executeCherryPickSelected()
            break

        case "cherryPickSingle":
            executeCherryPickSingle(item.payload.hash)
            break

        case "resetSoft":
            executeResetHead(item.payload.hash, ResetController.ResetMode.Soft)
            break

        case "resetMixed":
            executeResetHead(item.payload.hash, ResetController.ResetMode.Mixed)
            break

        case "resetHard":
            executeResetHead(item.payload.hash, ResetController.ResetMode.Hard)
            break

        case "pluginAction":
            if (root.pluginController?.pluginManager)
                root.pluginController.pluginManager.executeContextMenuAction(
                    item.payload.pluginId,
                    item.payload.itemId,
                    "commit",
                    { hash: item.payload.hash })
            break
        }
    }

    function executeCheckoutBranch(branchName) {
        handleContextResponse(root.branchController.checkoutBranch(branchName), "Checked out branch " + branchName)
    }

    function executeCheckoutCommit(commitHash) {
        handleContextResponse(root.branchController.checkoutCommit(commitHash), "Checked out commit " + commitHash.substring(0, 7))
    }

    function executePush(branchName, force) {
        root.remoteOperationsSession?.push(force, root.activeItem)
    }

    function remoteOfBranch(branchName) {
        let match = ""
        for (let remote of root.remoteOperationsSession?.remotes ?? []) {
            if (branchName.startsWith(remote.name + "/") && remote.name.length > match.length)
                match = remote.name
        }
        return match
    }


    function executeShowOnlyBranch(branchName) {
        root.branchFilter = branchName || ""
        refreshBranchFilterHeadHash()
        root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
    }

    function resetFilters() {
        root.filterText             = ""
        root.filterStartDate        = ""
        root.filterEndDate          = ""
        root.filterMode             = []
        root.branchFilter           = ""
        root.branchFilterHeadHash   = ""
        root.navigationRule         = "Commit"
    }

    function executeShowAllBranches() {
        root.branchFilter = ""
        root.branchFilterHeadHash = ""
        root.applyFilter(root.filterText, root.filterStartDate, root.filterEndDate, root.filterMode)
    }

    function refreshBranchFilterHeadHash() {
        root.branchFilterHeadHash = findBranchHeadHash(root.branchFilter)
    }

    function findBranchHeadHash(branchName) {
        if (!branchName || !root.branchController)
            return ""

        return root.branchHeadHashFrom(root.branchController.getBranches(), branchName)
    }

    function branchHeadHashFrom(branches, branchName) {
        if (!branchName || !branches)
            return ""

        for (var i = 0; i < branches.length; i++) {
            var branch = branches[i]
            if (branch && branch.name === branchName)
                return branch.targetHash || ""
        }

        return ""
    }

    function executeNewBranch(commitHash) {
        if (!root.addBranchPopup)
            return

        root.addBranchPopup.branchController    = root.branchController
        root.addBranchPopup.targetHash          = commitHash
        root.openPopup(root.addBranchPopup)
    }

    function executeNewTag(commitHash) {
        if (!root.addTagPopup)
            return

        root.addTagPopup.tagController  = root.tagController || null
        root.addTagPopup.targetHash     = commitHash
        root.openPopup(root.addTagPopup)
    }

    function browseFilesRequested(commitHash, commitMessage, commitDate) {
        commitFileBrowserPopup.openForCommit(commitHash, commitMessage, commitDate)
    }

    function executeMergeBranch(source, target) {
        mergeMethodPopup.sourceBranch = source
        mergeMethodPopup.targetBranch = target
        root.pendingMergeSource = source

        // mergeMethodPopup is declared in this panel's content, so it follows the panel by itself.
        mergeMethodPopup.open()
    }

    function performMerge(source, noFF, deleteBranch = false, pushRemote = false) {
        var res = root.mergeController.mergeBranchIntoCurrent(source, noFF)

        if (root.identityGuard.handle(res, "merge", function() {
            root.performMerge(source, noFF, deleteBranch, pushRemote)
        }))
            return

        if (root.mergeController.isMergeInProgress() && root.mergeController.hasMergeConflicts()) {
            root.showConflictWindow(mergeConflictPopup)
            root.notificationController.warning("Merge conflicts detected.", "Merge", 4000)
            root.reloadAll()
            return
        }

        let mergeSucceeded = res && res.success
        handleGitControllerResult(res, "Merge completed", mergeConflictPopup, "Merge")

        if (mergeSucceeded && res.data && res.data.autoDeleteSourceBranch === true)
            deleteBranch = true

        if (mergeSucceeded && deleteBranch && source !== root.branchController.getCurrentBranchName()) {
            let delRes = root.branchController.deleteBranch(source)
            if (delRes && delRes.success)
                root.notificationController.success("Branch '" + source + "' deleted", "Merge", 3000)
            else
                root.notificationController.error(delRes?.errorMessage || "Failed to delete branch", "Merge", 5000)
        }

        if (mergeSucceeded && pushRemote)
            root.executePush(root.branchController.getCurrentBranchName(), false)
    }

    function executeRebase(commitHash) {

        commitPlanPopup.show()

        AsyncGit.call(rebaseController, "startPreviewRebasePlan", ["", commitHash, ""],
            function(result) {
                if (!result.success) {
                    root.notificationController.error(result.errorMessage || "Failed to load rebase plan", "Rebase", 5000)
                    commitPlanPopup.close()
                    return
                }
                commitPlanPopup.showPlan(result.data)
            },
            function(error) {
                root.notificationController.error(error || "Failed to load rebase plan", "Rebase", 5000)
                commitPlanPopup.close()
            }
        )
    }

    function executeCherryPickSelected() {
        var hashes  = selectedCommitHashesInOrder();
        var res     = cherryPickController.cherryPickCommits(hashes);

        if (root.identityGuard.handle(res, "cherry-pick", function() { root.cherryPickCommits(hashes) }))
            return;

        handleGitControllerResult(res, "Cherry-pick completed", cherryPickConflictPopup, "Cherry-Pick");
    }

    //! Picks exactly these commits again, e.g. after "Who is making this commit?" was answered.
    function cherryPickCommits(hashes) {
        var res = cherryPickController.cherryPickCommits(hashes);
        handleGitControllerResult(res, "Cherry-pick completed", cherryPickConflictPopup, "Cherry-Pick");
    }

    function executeCherryPickSingle(commitHash) {
        var res = cherryPickController.cherryPickCommit(commitHash);

        if (root.identityGuard.handle(res, "cherry-pick", function() { root.executeCherryPickSingle(commitHash) }))
            return;

        handleGitControllerResult(res, "Cherry-pick completed", cherryPickConflictPopup, "Cherry-Pick");
    }

    function executeResetHead(commitHash, mode) {
        let branch = root.branchController.getCurrentBranchName()

        confirmCommandDialog.ask("Reset " + root.resetModeName(mode),
                                 root.resetWarning(mode, branch, commitHash),
                                 GitCommandText.reset(commitHash, mode),
                                 "Reset " + root.resetModeName(mode),
                                 { commitHash: commitHash, mode: mode })
    }

    function resetModeName(mode) {
        switch (mode) {
        case ResetController.ResetMode.Soft:  return "Soft"
        case ResetController.ResetMode.Mixed: return "Mixed"
        default:                              return "Hard"
        }
    }

    function resetWarning(mode, branch, commitHash) {
        let target = "'" + branch + "' to " + commitHash.substring(0, 7)

        switch (mode) {
        case ResetController.ResetMode.Soft:
            return "Move " + target + " and keep every change staged."
        case ResetController.ResetMode.Mixed:
            return "Move " + target + " and keep your changes, unstaged."
        default:
            return "Move " + target + " and discard every change in the working tree. This cannot be undone."
        }
    }

    function performResetHead(commitHash, mode) {
        let res = root.resetController.resetHead(commitHash, mode)

        if (res.success) {
            root.notificationController.success("Reset completed successfully", "Reset", 3000)
            root.reloadAll()
        } else {
            root.notificationController.error(res.errorMessage, "Reset", 5000)
        }
    }

    function showConflictWindow(conflictPopup) {
        conflictPopup.ontoRef = root.branchController?.getCurrentBranchName() ?? ""
        conflictPopup.show()
    }

    function handleGitControllerResult(res, successMsg, conflictPopup, commandName) {
        if (res && res.success) {
            notificationController.success(successMsg, commandName, 3000)
        }
        else if (res && res.data && (res.data.status === "conflict" || res.data.hasConflicts)) {
            root.showConflictWindow(conflictPopup);
            notificationController.warning(commandName + " conflicts detected.", commandName, 4000);
        }
        else {
            notificationController.error(res ? res.errorMessage : commandName + " failed", commandName, 5000);
        }

        root.reloadAll();
    }

    function handleItemDoubleClick(data, button, modifiers, idx) {
        if (button !== Qt.LeftButton || !data)
            return

        if (data.isUncommitted || data.isStash || data.hash === root.headHash)
            return

        let isHead      = data.isHead || false
        var branches    = data.branchNames || []
        var shortHash   = data.shortHash || data.hash.substring(0, 7)

        if (!isHead) {
            var checkoutCommitRes = root.branchController.checkoutCommit(data.hash)
            handleContextResponse(checkoutCommitRes, "Checked out commit " + shortHash)
            return
        }

        var allBranches = root.branchController.getBranches()
        var localNames  = {}
        for (var i = 0; i < allBranches.length; i++) {
            var b = allBranches[i]
            if (b && b.isLocal) localNames[b.name] = true
        }

        // One entry per branch the checkout would land on. Local branch names may contain slashes
        // (fix/...), so only a known remote prefix is stripped; a remote branch whose local branch
        // exists stands for that local branch, which is what checking it out switches to.
        var seen    = {}
        var entries = []
        for (var j = 0; j < branches.length; j++) {
            var name = branches[j]
            if (name.endsWith("/HEAD"))
                continue

            var entry
            if (localNames[name]) {
                entry = { name: name, isLocal: true, remote: "" }
            } else {
                var remote    = root.remoteOfBranch(name)
                var localName = remote !== "" ? name.substring(remote.length + 1)
                                              : name.replace(/^[^/]+\//, "")
                entry = localNames[localName]
                        ? { name: localName, isLocal: true, remote: "" }
                        : { name: name, isLocal: false, remote: remote, localName: localName }
            }

            if (seen[entry.name])
                continue
            seen[entry.name] = true
            entries.push(entry)
        }

        if (entries.length === 0)
            return

        if (entries.length === 1) {
            handleCheckoutBranchOrCreate(entries[0].name, data.hash)
        } else {
            checkoutBranchSelector.commitHash = data.hash
            checkoutBranchSelector.branches = entries
            checkoutBranchSelector.open()
        }
    }

    function handleCheckoutBranchOrCreate(branchName, commitHash) {
        var allBranches = root.branchController.getBranches()
        var localNames  = {}
        for (var i = 0; i < allBranches.length; i++) {
            var b = allBranches[i]
            if (b && b.isLocal) localNames[b.name] = true
        }

        if (localNames[branchName]) {
            handleContextResponse(root.branchController.checkoutBranch(branchName), "Checked out branch " + branchName)
            return
        }

        var remote    = root.remoteOfBranch(branchName)
        var localName = remote !== "" ? branchName.substring(remote.length + 1)
                                      : branchName.replace(/^[^/]+\//, "")
        var createRes = root.branchController.createBranch(commitHash, localName)
        if (!createRes.success) {
            handleContextResponse(createRes, "")
            return
        }

        if (remote !== "")
            root.remoteController?.setUpstream(localName, remote, localName)

        handleContextResponse(root.branchController.checkoutBranch(localName), "Created and checked out branch " + localName)
    }

    function handleContextResponse(res, successMsg) {
        if (res && res.success)
            root.notificationController.success(successMsg, "Checkout", 3000)

        else
            root.notificationController.error(res ? (res.errorMessage || "Operation failed") : "Operation failed", "Operation Error", 5000)

        root.selectedCommit = null
        root.selectedCommitHashes = []
        root.lastSelectedIndex = -1
        root.reloadAll()
    }

    /*!
     * Gives the commit list keyboard focus once the current event (e.g. a popup closing) has settled.
     */
    function focusCommitList() {
        Qt.callLater(function() {
            commitsListView.forceActiveFocus()
        })
    }

    function selectNext(rule) {
        var idx     = Navigation.selectedIndex(root.commits, root.selectedCommit)
        var result  = Navigation.selectNext(root.commits, root.selectedCommit, idx, root.navigationRule, rule)

        if (!result) {
            return
        }

        root.applyNavigationResult(result, rule)
    }

    /*!
     * Selects the commit found by the navigation helpers, the same way a click on it would.
     */
    function applyNavigationResult(result, rule) {
        if (rule !== undefined) {
            root.navigationRule = rule
        }

        if (result.selected.isUncommitted) {
            root.selectedCommitHashes = []
            root.lastSelectedIndex = result.index
        } else {
            setSingleSelection(result.selected, result.index)
        }

        root.selectedCommit = result.selected
        root.commitClicked(result.selected.isUncommitted ? "__uncommitted__" : result.selected.hash)

        if (result.scroll) {
            root.focusCommitIndex(result.index)
        }
    }

    /*!
     * Called when "previous" navigation reaches the end of the loaded commits without a match.
     * Loads the next page and retries, until a match is found or there is nothing left to load.
     */
    function loadMoreAndSelectPrevious(rule) {
        if(!root.hasMoreCommits || root.isLoadingMore) {
            return
        }

        var offsetBefore = root.commitsOffset
        root.loadMoreCommits()

        if(root.commitsOffset === offsetBefore) {
            return
        }

        Qt.callLater(function() {
            root.selectPrevious(rule)
        })
    }

    function selectPrevious(rule) {
        var idx     = Navigation.selectedIndex(root.commits, root.selectedCommit)
        var result  = Navigation.selectPrevious(root.commits, root.selectedCommit, idx, root.navigationRule, rule)

        if (!result) {
            root.loadMoreAndSelectPrevious(rule)
            return
        }

        root.applyNavigationResult(result, rule)
    }
}
