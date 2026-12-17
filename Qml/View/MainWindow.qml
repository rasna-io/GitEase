import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase_Style
import GitEase_Style_Impl
import GitEase

/*! ***********************************************************************************************
 * MainWindow
 * ************************************************************************************************/
Rectangle {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property UiSession uiSession: null

    property bool utilityPanelOpen: false

    property bool utilityPanelReady: false

    /* Object Properties
     * ****************************************************************************************/
    color: Style.colors.primaryBackground

    /* Plugin page host — dynamically instantiated for each registered IPagePlugin
     * ****************************************************************************************/
    Component {
        id: pluginPageComponent
        Page {
            id: pluginHostPage
            property url pluginUrl: ""
            property bool pluginQmlLoaded: false
            isPlugin: true

            // Only compile/load plugin QML when the user opens this page. Eager
            // loads during PluginManager startup were freezing the UI thread.
            readonly property bool shouldLoadPlugin: SwipeView.isCurrentItem
                                                     || pluginHostPage.pluginQmlLoaded

            function onPageActivated() {
                pluginLoader.item?.onPageActivated?.()
            }

            Loader {
                id: pluginLoader
                anchors.fill: parent
                asynchronous: true
                active: pluginHostPage.shouldLoadPlugin && pluginHostPage.pluginUrl.toString() !== ""
                source: active ? pluginHostPage.pluginUrl : ""
                onLoaded: {
                    pluginHostPage.pluginQmlLoaded = true
                    root.injectPluginHostProperties(item)
                }
                onStatusChanged: {
                    if (status === Loader.Error)
                        console.error("[MainWindow] Failed to load plugin page:", source)
                }
            }

            // Simple waiter only — not the marketplace card grid (that belongs on PluginsPage).
            BusyWaiter {
                accentColor: Style.colors.accent
                anchors.fill: parent
                visible: pluginLoader.status === Loader.Loading
                running: visible
                message: "Loading page"
                color: "transparent"
            }
        }
    }

    /* Core pages that are not on screen at start-up. They are created after the first frame,
     * in the order listed here, so choosing a repository does not wait for them.
     * ****************************************************************************************/
    readonly property var deferredPageOrder: ["committing", "plugins"]

    property var deferredPageComponents: ({
        "committing": committingPageComponent,
        "plugins":    pluginsPageComponent
    })

    // Keeps the running incubators alive until their page has been added to the SwipeView.
    property var deferredPageIncubators: ({})

    Component {
        id: committingPageComponent

        CommittingPage {
            appModel: root.uiSession?.appModel
            repositoryController: root.uiSession?.repositoryController
            statusController: root.uiSession?.statusController
            branchController: root.uiSession?.branchController
            commitController: root.uiSession?.commitController
            remoteController: root.uiSession?.remoteController
            remoteOperationsSession: root.uiSession?.remoteOperationsSession
            userProfileController: root.uiSession?.userProfileController
            stashController: root.uiSession?.stashController
            notificationController: root.uiSession?.notificationController
            userAuthenticationPopup: root.uiSession?.popups?.userAuthenticationPopup
            uiSessionPopups: root.uiSession?.popups
            pluginController: root.uiSession?.pluginController
            terminalController: root.uiSession?.terminalController
            guideController: root.uiSession?.guideController
            gitStateNotifier: root.uiSession?.gitStateNotifier
            identityGuard: root.uiSession?.identityGuard
            textDirectionController: root.uiSession?.textDirectionController
            gitTreeController: root.uiSession?.gitTreeController
        }
    }

    Component {
        id: pluginsPageComponent

        PluginsPage {
            appModel: root.uiSession?.appModel
            pluginController: root.uiSession?.pluginController
            guideController: root.uiSession?.guideController
        }
    }

    Timer {
        id: deferredPagesTimer

        interval: 50
        repeat: false
        running: true

        onTriggered: {
            deferredPagesTimer.stop()
            root.utilityPanelReady = true
            root.startNextDeferredPage()
        }
    }

    /* Wiring
     * ****************************************************************************************/
    Component.onCompleted: {
        if(!uiSession) {
            return
        }

        uiSession.pageController = {
            createPage: root.addPluginPage,
            removePage: root.removePluginPage
        }
        let early = uiSession.pluginController.registeredPages
        for (let p of early)
            addPluginPage(p.id, p.title, p.qmlUrl, p.icon)
    }

    /* Functions
     * ****************************************************************************************/
    function findPage(pageId) {
        let pages = pageSwipeView.contentChildren
        for(let i = 0; i < pages.length; i++) {
            if(pages[i].pageId === pageId) {
                return pages[i]
            }
        }
        return null
    }

    function corePageCount() {
        let pages = pageSwipeView.contentChildren
        let count = 0
        for(let i = 0; i < pages.length; i++) {
            if(!pages[i].isPlugin) {
                ++count
            }
        }
        return count
    }

    function startNextDeferredPage() {
        for(let pageId of root.deferredPageOrder) {
            if(root.findPage(pageId)) {
                continue
            }

            if(!root.deferredPageIncubators[pageId]) {
                root.startDeferredPage(pageId)
            }

            return
        }
    }

    function startDeferredPage(pageId) {
        let incubator = root.deferredPageComponents[pageId].incubateObject(null, {}, Qt.Asynchronous)
        root.deferredPageIncubators[pageId] = incubator

        if(incubator.status === Component.Loading) {
            incubator.onStatusChanged = function() {
                root.finishDeferredPage(pageId)
            }
        } else {
            root.finishDeferredPage(pageId)
        }
    }

    function finishDeferredPage(pageId) {
        let incubator = root.deferredPageIncubators[pageId]
        if(!incubator || incubator.status === Component.Loading) {
            return
        }

        delete root.deferredPageIncubators[pageId]

        if(incubator.status !== Component.Ready) {
            console.error("[MainWindow] Failed to create page:", pageId)
            return
        }

        if(!root.findPage(pageId)) {
            pageSwipeView.insertItem(root.corePageCount(), incubator.object)
        }

        root.startNextDeferredPage()
    }

    function ensureDeferredPage(pageId) {
        if(!(pageId in root.deferredPageComponents)) {
            return
        }

        for(let id of root.deferredPageOrder) {
            if(!root.findPage(id)) {
                if(!root.deferredPageIncubators[id]) {
                    root.startDeferredPage(id)
                }

                let incubator = root.deferredPageIncubators[id]
                if(incubator) {
                    incubator.forceCompletion()
                    root.finishDeferredPage(id)
                }
            }

            if(id === pageId) {
                return
            }
        }
    }

    function addPluginPage(id, title, qmlUrl, icon) {
        if(root.findPage(id)) {
            return
        }

        // Lightweight shell only — plugin QML loads lazily when the page is shown.
        let page = pluginPageComponent.createObject(pageSwipeView, {
            pageId: id, title: title, icon: icon, pluginUrl: qmlUrl
        })
        pageSwipeView.addItem(page)
    }

    function removePluginPage(pageId) {
        let pages = pageSwipeView.contentChildren
        for (let i = 0; i < pages.length; i++) {
            if (!pages[i].isPlugin || pages[i].pageId !== pageId)
                continue

            let page = pages[i]
            if (pageSwipeView.currentIndex === i)
                pageSwipeView.setCurrentIndex(0)

            // Clear the loader source before teardown so the plugin QML unloads cleanly.
            if (page.hasOwnProperty("pluginUrl"))
                page.pluginUrl = ""

            pageSwipeView.removeItem(page)
            if (page)
                page.destroy()
            return
        }
    }

    function injectPluginHostProperties(item) {
        if (!item || !root.uiSession)
            return

        const session = root.uiSession
        const pluginManager = session.pluginController?.pluginManager ?? null

        function bindIf(name, getter) {
            if (item.hasOwnProperty(name))
                item[name] = Qt.binding(getter)
        }

        bindIf("pluginManager",            function() { return pluginManager })
        bindIf("eventBus",                 function() { return pluginManager })
        bindIf("pluginController",         function() { return session.pluginController })
        bindIf("repositoryController",     function() { return session.repositoryController })
        bindIf("branchController",         function() { return session.branchController })
        bindIf("remoteController",         function() { return session.remoteController })
        bindIf("commitController",         function() { return session.commitController })
        bindIf("statusController",         function() { return session.statusController })
        bindIf("tagController",            function() { return session.tagController })
        bindIf("ignoreController",         function() { return session.ignoreController })
        bindIf("gitStateNotifier",         function() { return session.gitStateNotifier })
        bindIf("notificationController",   function() { return session.notificationController })
        bindIf("guideController",          function() { return session.guideController })
        bindIf("userAuthenticationPopup",  function() { return session.popups?.userAuthenticationPopup })
        bindIf("uiSessionPopups",          function() { return session.popups })
        bindIf("appModel",                 function() { return session.appModel })

        if (item.hasOwnProperty("pluginId") && item.pluginId === "")
            item.pluginId = item.pageId || ""
    }

    function switchToPageById(pageId) {
        root.ensureDeferredPage(pageId)

        let pages = pageSwipeView.contentChildren
        let targetIndex = -1
        for (let i = 0; i < pages.length; i++) {
            if (pages[i].pageId === pageId) {
                targetIndex = i
                break
            }
        }
        if (targetIndex < 0)
            return

        let current = pageSwipeView.currentItem
        if (current?.onPageChange) {
            current.onPageChange(accepted => {
                if (!accepted)
                    return

                pageSwipeView.setCurrentIndex(targetIndex)
                pages[targetIndex]?.onPageActivated?.()
                utilityPanelLoader.item?.reload()
            })
        } else {
            pageSwipeView.setCurrentIndex(targetIndex)
            pages[targetIndex]?.onPageActivated?.()
            utilityPanelLoader.item?.reload()
        }
    }

    /* Children
     * ****************************************************************************************/
    Connections {
        target: root.uiSession ? root.uiSession.shellController : null

        function onPageRequested(pageId) {
            root.switchToPageById(pageId)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        //Header
        Header {
            Layout.minimumHeight: Style.dp(44)
            Layout.maximumHeight: Style.dp(44)
            Layout.fillWidth: true

            windowController: root.uiSession.windowController
            content: pageSwipeView.currentItem?.headerContent ?? null
            pluginManager: root.uiSession?.pluginController?.pluginManager ?? null
            utilityPanelOpen: root.utilityPanelOpen

            onUtilityPanelToggleRequested: root.utilityPanelOpen = !root.utilityPanelOpen
        }

        AppLoadingBanner {
            Layout.fillWidth: true
            Layout.leftMargin: Style.dp(12)
            Layout.rightMargin: Style.dp(12)
            Layout.topMargin: visible ? Style.dp(8) : 0
            Layout.bottomMargin: visible ? Style.dp(4) : 0
            running: !!(root.uiSession?.pluginController?.pluginsLoading)
            message: "Loading plugins"
            pendingCount: root.uiSession?.pluginController?.pluginsPendingCount ?? 0
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            NavigationRail {
                id: navigationRail
                anchors {
                    left: parent.left
                    top: parent.top
                    bottom: parent.bottom
                }

                z: 1

                appModel: root.uiSession?.appModel
                repositoryController: root.uiSession?.repositoryController
                userProfileController: root.uiSession?.userProfileController
                notificationController: root.uiSession?.notificationController
                guideController: root.uiSession?.guideController
                userInfoSelectionPopup: root.uiSession?.popups?.userInfoSelectionPopup
                gitStateNotifier: root.uiSession?.gitStateNotifier

                pages: pageSwipeView.contentChildren
                currentPageId: pageSwipeView.currentItem?.pageId ?? ""

                onPageSelected: function (pageId) {
                    root.switchToPageById(pageId)
                }

                onNewRepositoryRequested: function () {
                    let popup = root.uiSession?.popups?.repositorySelectorPopup
                    popup.repositoryController = Qt.binding(function () {return uiSession.repositoryController})
                    popup.recentRepositories = Qt.binding(function () {return uiSession.appModel.recentRepositories})
                    popup.appModel = Qt.binding(function () {return uiSession.appModel})
                    popup.open()
                }

                onOpenSettingsRequested: {
                    let settingsPopup = root.uiSession?.popups?.settingsPopup
                    settingsPopup.appModel = root.uiSession.appModel
                    settingsPopup.updateController = root.uiSession.updateController
                    settingsPopup.fileIO = root.uiSession.appModel.fileIO
                    settingsPopup.guideController = root.uiSession.guideController
                    settingsPopup.switchToPageById = root.switchToPageById
                    settingsPopup.openUtilityPanel = function(open) {
                        root.utilityPanelOpen = open
                    }
                    settingsPopup.open()
                }
                
                onOpenNotificationsRequested: {
                    let notificationPopup = root.uiSession?.popups?.notificationCenterPopup
                    if (notificationPopup) {
                        notificationPopup.notificationController = root.uiSession.notificationController
                        notificationPopup.open()
                    }
                }
            }

            SplitView {
                anchors {
                    left: navigationRail.right
                    right: parent.right
                    top: parent.top
                    bottom: parent.bottom
                    margins: 0
                }
                width: parent.width - navigationRail.collapsedWidth - (anchors.leftMargin + anchors.rightMargin)
                orientation: Qt.Vertical

                handle: SplitViewHandle {
                    orientation: Qt.Vertical
                }

                Rectangle {
                    id: diffViewRect
                    SplitView.fillWidth: true
                    SplitView.minimumHeight: 500
                    SplitView.fillHeight: true
                    color: Style.colors.primaryBackground
                    radius: 6

                    SwipeView {
                        id: pageSwipeView
                        anchors {
                            left: parent.left
                            top: parent.top
                            bottom: parent.bottom
                            right: utilityPanelHost.left
                        }

                        // Page switching is driven by the NavigationRail only.
                        interactive: false

                        // Switch pages instantly instead of sliding/dragging between them.
                        contentItem: ListView {
                            id: pageContent

                            model: pageSwipeView.contentModel
                            interactive: false
                            currentIndex: pageSwipeView.currentIndex
                            orientation: ListView.Horizontal
                            snapMode: ListView.NoSnap
                            boundsBehavior: Flickable.StopAtBounds
                            highlightRangeMode: ListView.NoHighlightRange
                            highlightMoveDuration: 0
                            highlightResizeDuration: 0

                            property bool hasPresentedPage: false

                            function pinCurrentPage() {
                                if (width > 0 && count > 0)
                                    contentX = originX + currentIndex * width
                            }

                            onWidthChanged: pinCurrentPage()
                            onContentWidthChanged: pinCurrentPage()
                            onCountChanged: pinCurrentPage()

                            onCurrentIndexChanged: {
                                pinCurrentPage()

                                if (!hasPresentedPage) {
                                    hasPresentedPage = true
                                    return
                                }

                                if (!Style.motionEnabled) {
                                    opacity = 1
                                    scale = 1
                                    return
                                }

                                opacity = 0
                                scale = 0.985
                                pageTransition.restart()
                            }

                            ParallelAnimation {
                                id: pageTransition

                                NumberAnimation {
                                    target: pageContent
                                    property: "opacity"
                                    to: 1
                                    duration: Style.motionMedium
                                    easing.type: Easing.OutCubic
                                }

                                NumberAnimation {
                                    target: pageContent
                                    property: "scale"
                                    to: 1
                                    duration: Style.motionMedium
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }

                        GraphViewPage {
                            onUtilityPanelReloadRequested: utilityPanelLoader.item?.reload()

                            appModel: root.uiSession?.appModel
                            branchController: root.uiSession?.branchController
                            remoteController: root.uiSession?.remoteController
                            remoteOperationsSession: root.uiSession?.remoteOperationsSession
                            userAuthenticationPopup: root.uiSession?.popups?.userAuthenticationPopup
                            commitController: root.uiSession?.commitController
                            statusController: root.uiSession?.statusController
                            repositoryController: root.uiSession?.repositoryController
                            notificationController: root.uiSession?.notificationController
                            uiSessionPopups: root.uiSession?.popups
                            stashController: root.uiSession?.stashController
                            conflictController: root.uiSession?.conflictController
                            mergeController: root.uiSession?.mergeController
                            rebaseController: root.uiSession?.rebaseController
                            cherryPickController: root.uiSession?.cherryPickController
                            tagController: root.uiSession?.tagController
                            gitTreeController: root.uiSession?.gitTreeController
                            resetController: root.uiSession?.resetController
                            terminalController: root.uiSession?.terminalController
                            pluginController: root.uiSession?.pluginController
                            guideController: root.uiSession?.guideController
                            layoutController: root.uiSession?.layoutController
                            gitStateNotifier: root.uiSession?.gitStateNotifier
                            identityGuard: root.uiSession?.identityGuard
                            textDirectionController: root.uiSession?.textDirectionController
                        }

                        Component.onCompleted: {
                            let requestedPageId = root.uiSession?.shellController?.arguments?.["page"]
                            if (requestedPageId)
                                root.switchToPageById(requestedPageId)
                        }
                    }

                    Item {
                        id: utilityPanelHost
                        anchors {
                            right: parent.right
                            top: parent.top
                            bottom: parent.bottom
                        }
                        width: utilityPanelLoader.item ? utilityPanelLoader.item.animatedWidth : 0

                        Loader {
                            id: utilityPanelLoader
                            anchors.fill: parent
                            asynchronous: true
                            active: root.utilityPanelReady || root.utilityPanelOpen

                            sourceComponent: UtilityPanel {
                                anchors {
                                    right: parent.right
                                    top: parent.top
                                    bottom: parent.bottom
                                }
                                width: animatedWidth
                                open: root.utilityPanelOpen

                                branchController        : root.uiSession?.branchController
                                remoteController        : root.uiSession?.remoteController
                                remoteOperationsSession : root.uiSession?.remoteOperationsSession
                                repositoryController    : root.uiSession?.repositoryController
                                commitController        : root.uiSession?.commitController
                                statusController        : root.uiSession?.statusController
                                stashController         : root.uiSession?.stashController
                                tagController           : root.uiSession?.tagController
                                rebaseController        : root.uiSession?.rebaseController
                                conflictController      : root.uiSession?.conflictController
                                bundleController        : root.uiSession?.bundleController
                                activityController      : root.uiSession?.activityController
                                notificationController  : root.uiSession?.notificationController
                                guideController         : root.uiSession?.guideController
                                userAuthenticationPopup : root.uiSession?.popups?.userAuthenticationPopup
                                uiSessionPopups         : root.uiSession?.popups
                                pluginController        : root.uiSession?.pluginController
                                gitTreeController       : root.uiSession?.gitTreeController
                                gitStateNotifier        : root.uiSession?.gitStateNotifier
                                identityGuard           : root.uiSession?.identityGuard
                                textDirectionController : root.uiSession?.textDirectionController
                            }
                        }
                    }
                }

                Item {
                    id: terminalHost
                    SplitView.fillWidth: true
                    SplitView.minimumHeight: 0
                    SplitView.preferredHeight: terminalHost.animHeight
                    clip: true

                    property real animHeight: 250
                    property real openHeight: 250
                    property bool animRunning: false

                    visible: !terminalRect.isMinimized || terminalHost.animHeight > 0

                    onHeightChanged: {
                        if (!terminalRect.isMinimized && !terminalHost.animRunning
                                && terminalHost.height > 0)
                            terminalHost.openHeight = terminalHost.height
                    }

                    function animateTo(target) {
                        if (!Style.motionEnabled) {
                            terminalHost.animHeight = target
                            return
                        }

                        terminalHost.animRunning = true
                        heightAnim.from = terminalHost.height
                        heightAnim.to = target
                        heightAnim.restart()
                    }

                    NumberAnimation {
                        id: heightAnim

                        target: terminalHost
                        property: "animHeight"
                        duration: Style.motionMedium
                        easing.type: Easing.OutCubic
                        onStopped: terminalHost.animRunning = false
                    }

                    Terminal {
                        id: terminalRect

                        anchors.fill: parent
                        minimizable: true
                        isMinimized: true
                        layoutController: root.uiSession?.layoutController
                        layoutId: "mainWindow.terminal"
                        currentRepositoryName: root.uiSession?.appModel?.currentRepository?.name || ""
                        terminalController: root.uiSession?.terminalController
                    }

                    Connections {
                        target: terminalRect
                        function onIsMinimizedChanged() {
                            terminalHost.animateTo(terminalRect.isMinimized ? 0 : terminalHost.openHeight)
                        }
                    }

                    Component.onCompleted: {
                        terminalHost.animHeight = terminalRect.isMinimized ? 0 : terminalHost.openHeight
                    }
                }
            }
        }

        MinimizedPanels {
            layoutController: root.uiSession?.layoutController
        }
    }

    // Guide overlay — sits above all content; spotlight + tooltip rendered here
    GuideOverlay {
        anchors.fill: parent
        z: 100
        guideController: root.uiSession?.guideController
    }
}
