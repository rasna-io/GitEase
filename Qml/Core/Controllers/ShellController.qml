import QtQuick

import GitEase
import GitEase_Style

/*! ***********************************************************************************************
 * ShellController
 * Manages the Commands of cmd
 * ************************************************************************************************/

QtObject {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    required property RepositoryController      repositoryController
    required property NotificationController    notificationController

    property          var                   arguments:              ({})
    property          string                selectedPath:           ""
    property          bool                  commandExecuted:        false

    /* Signals
     * ****************************************************************************************/

    /* Children
     * ****************************************************************************************/
    Component.onCompleted: {
        root.handleArguments(Qt.application.arguments, true)

        SingleInstance.markReady()
    }
    /* Functions
     * ****************************************************************************************/

    // Handles one command line. `atStartup` is true for this process' own arguments and false for
    // a command handed over by a later launch.
    function handleArguments(list, atStartup) {
        let parsed = ({})
        list.forEach(a => {
            if (a.startsWith("--")) {
                let eq = a.indexOf("=")
                if (eq < 0)
                    parsed[a.substring(2)] = true
                else
                    parsed[a.substring(2, eq)] = a.substring(eq + 1)
            }
        })

        // Each command starts clean: an old --stash-pop must not be seen again.
        root.arguments = parsed
        console.log(`[Shell] ${atStartup ? "start" : "handed over"}:`, JSON.stringify(parsed))

        // --path=""
        if(!parsed["path"]) {
            if (!atStartup)
                root.activateRequested()
            return
        }

        root.selectedPath = repositoryController?.appModel?.fileIO.pathNormalizer(parsed["path"])

        // --init
        let done = false
        if(parsed["init"]) {
            done = !!repositoryController?.gitInit(root.selectedPath)

            // "Initialize" on a folder that already is a repository: just open it.
            if (!done)
                done = !!repositoryController?.openRepository(root.selectedPath)
        } else { // --open
            done = !!repositoryController?.openRepository(root.selectedPath)
        }

        if (atStartup) {
            root.commandExecuted = done
        } else if (done) {
            // Never set back to false here: Main.qml shows the whole application while it is
            // true, so a failed command must not tear down the window that is already open.
            root.commandExecuted = true
        }

        if(!done) {
            let action = parsed["init"] ? "init" : "open"
            notificationController.error(`can't ${action} ${parsed["path"]}`, ` Repository ${action} failed`, 5000)
            if (!atStartup)
                root.activateRequested()
            return
        }

        // --page=page name. At startup MainWindow.qml reads it itself once its pages exist; for a
        // command handed over to a window that is already showing, the page is switched here.
        if (!atStartup && parsed["page"] && parsed["page"] !== true)
            root.pageRequested(parsed["page"])

        // Handle stash commands
        if (parsed["stash-pop"])
            root.runStash("pop", () => root.stashController?.pop(0))

        if (parsed["stash-apply"])
            root.runStash("apply", () => root.stashController?.apply(0))

        if (parsed["stash-drop"])
            root.runStash("drop", () => root.stashController?.remove(0))

        if (!atStartup)
            root.activateRequested()
    }
}
