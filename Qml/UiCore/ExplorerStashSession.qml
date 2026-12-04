import QtQuick

import GitEase

/*! ***********************************************************************************************
 * ExplorerStashSession
 * Runs Explorer's stash items (--stash=<create|pop|apply|list>) in a GitEase whose main window
 * stays hidden, like TortoiseGit's stash commands:
 *  - create: the app's "create stash" form (AddStashPopup)
 *  - pop / apply: run at once on the latest stash, then show the result (CommandResultWindow),
 *    unless the user chose "Don't show this again"; failures are always shown
 *  - list: the app's Stashes dock in a window (StashListWindow); dropping a stash is done there
 * Like TortoiseGit's dialogs, the window stays over the Explorer window it was started from, and
 * that Explorer window cannot be used until the window closes (see ExplorerWindow). The process
 * ends when its window closes, or a few seconds after its last message.
 * ************************************************************************************************/
QtObject {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property UiSession       session: null
    property UiSessionPopups popups:  null

    property string repositoryPath: ""
    property string repositoryName: ""

    property var currentWindow: null

    /* Children
     * ****************************************************************************************/
    // Lets a closing message be read before the process ends
    property Timer quitTimer: Timer {
        interval: 4500
        repeat: false
        onTriggered: Qt.quit()
    }

    property Component resultWindowComponent: Component { CommandResultWindow {} }
    property Component listWindowComponent:   Component { StashListWindow {} }

    /* Functions
     * ****************************************************************************************/
    function start() {
        if (!root.popups) {
            root.finish(qsTr("The stash window could not be opened"), "error")
            return
        }

        const shell = root.session.shellController
        const prepared = shell.prepareStash()
        if (prepared.error) {
            root.finish(prepared.error, "error")
            return
        }

        root.repositoryPath = prepared.path
        root.repositoryName = prepared.name

        switch (shell.stashAction) {
        case "create": root.createStash(); break
        case "pop":    root.runOnLatestStash("pop"); break
        case "apply":  root.runOnLatestStash("apply"); break
        case "list":   root.showList(); break
        }
    }

    // Stash Changes...: the app's own "create stash" form
    function createStash() {
        const status = root.session.statusController.status()
        const changed = status.success && status.data.some(file => file.isStaged || file.isUnstaged
                                                                   || file.isUntracked)
        if (!changed) {
            root.finish(qsTr("There are no local changes to stash"), "info")
            return
        }

        const popup = root.popups.addStashPopup

        root.popups.identityPromptPopup.hostItem = popup.contentItem

        popup.hostItem = null   // centred on the screen, with its own taskbar button
        popup.title = qsTr("Create Stash - %1").arg(root.repositoryName)
        popup.stashController = root.session.stashController
        popup.statusController = root.session.statusController

        let created = false
        popup.stashCreated.connect(() => created = true)
        root.whenClosed(popup, () => created ? root.finish(qsTr("Stash created"), "success")
                                             : Qt.quit())
        ExplorerWindow.blockWhileOpen(popup)
        popup.show()
    }

    // Stash Pop / Stash Apply: run at once on the latest stash, then report
    function runOnLatestStash(action) {
        const stashes = root.session.stashController.list()
        if (!stashes.success || !stashes.data || stashes.data.length === 0) {
            root.finish(qsTr("This repository has no stashes"), "info")
            return
        }

        const name = (stashes.data[0].message || "").trim() || "stash@{0}"
        const isPop = action === "pop"
        const command = isPop ? GitCommandText.stashPop(0, true) : GitCommandText.stashApply(0, true)
        const result = isPop ? root.session.stashController.pop(0, true)
                             : root.session.stashController.apply(0, true)

        if (result.success) {
            const title = isPop ? qsTr("Stash popped") : qsTr("Stash applied")

            if (!root.session.appModel.appSettings.generalSettings.showExplorerStashResult) {
                root.finish(qsTr("%1: %2").arg(title).arg(name), "success")
                return
            }

            root.showResult({
                success: true,
                title: title,
                message: isPop ? qsTr("\"%1\" was restored to your working tree and removed from the stash list.").arg(name)
                               : qsTr("\"%1\" was restored to your working tree. It stays in the stash list.").arg(name),
                command: command,
                actionText: qsTr("Open in GitEase"),
                checkboxText: qsTr("Don't show this again")
            })
            return
        }

        const status = root.session.statusController.status()
        const conflicted = status.success && status.data.some(file => file.isConflicted)

        let reason = (result.errorMessage || "").replace(/^Failed to (pop|apply) stash:\s*/, "").trim()
        reason = reason.length > 0 ? reason.charAt(0).toUpperCase() + reason.slice(1)
                                   : qsTr("Git refused the change")
        if (!reason.endsWith("."))
            reason += "."

        root.showResult({
            success: false,
            title: isPop ? qsTr("Stash pop failed") : qsTr("Stash apply failed"),
            message: conflicted
                     ? qsTr("\"%1\" was applied, but some files now have conflicts to resolve. The stash was kept.").arg(name)
                     : qsTr("%1 Nothing was changed and the stash was kept.").arg(reason),
            command: command,
            actionText: conflicted ? qsTr("Resolve in GitEase") : qsTr("Open in GitEase")
        })
    }

    // Stash List...: every stash of the folder, with diff and Pop / Apply / Drop
    function showList() {
        const window = root.listWindowComponent.createObject(null, {
            session: root.session,
            popups: root.popups,
            repositoryName: root.repositoryName
        })

        root.popups.identityPromptPopup.hostItem = root.popups.addStashPopup.contentItem

        root.whenClosed(window, () => Qt.quit())
        ExplorerWindow.blockWhileOpen(window)
        window.show()
    }

    function showResult(options) {
        const window = root.resultWindowComponent.createObject(null)

        window.actionRequested.connect(() => SingleInstance.openInGitEase(root.repositoryPath, "committing"))

        window.finished.connect(dontShowAgain => {
            if (dontShowAgain) {
                root.session.appModel.appSettings.generalSettings.showExplorerStashResult = false
                root.session.appModel.save()
            }
        })

        root.whenClosed(window, () => Qt.quit())
        ExplorerWindow.blockWhileOpen(window)
        window.showResult(options)
    }

    // Keeps the window alive while it is open, and runs onClosed once it is closed
    function whenClosed(window, onClosed) {
        root.currentWindow = window
        const handler = function() {
            if (window.visible)
                return
            window.visibleChanged.disconnect(handler)
            onClosed()
        }
        window.visibleChanged.connect(handler)
    }

    // Only a message is left to show: show it and end shortly after
    function finish(message, kind) {
        const notifications = root.session.notificationController
        if (kind === "success")
            notifications.success(message, qsTr("Stash"), 4000)
        else if (kind === "error")
            notifications.error(message, qsTr("Stash"), 4000)
        else
            notifications.info(message, qsTr("Stash"), 4000)

        root.quitTimer.start()
    }
}
