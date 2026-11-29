import QtQuick

import GitEase
import GitEase_Style

/*! ***********************************************************************************************
 * ShellController
 * Manages the Commands of cmd
 *
 * The same command line is handled in two situations:
 *  - when GitEase starts (Qt.application.arguments), and
 *  - when a later launch hands its command to this running GitEase (SingleInstance), so that
 *    Explorer's right-click actions reuse one window instead of opening many.
 * A repository that is already open is only selected; a new one is added next to the others.
 * ************************************************************************************************/

QtObject {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    required property RepositoryController      repositoryController
    required property NotificationController    notificationController
    required property StashController           stashController

    property          var                   arguments:              ({})
    property          string                selectedPath:           ""
    property          bool                  commandExecuted:        false

    /* Signals
     * ****************************************************************************************/

    //! A command that was handed over asks for this page (--page=<id>).
    signal pageRequested(string pageId)

    //! A command was handed over: bring the window to the front.
    signal activateRequested()

    /* Children
     * ****************************************************************************************/
    Component.onCompleted: {
        root.handleArguments(Qt.application.arguments, true)

        SingleInstance.markReady()
    }

    property Connections handedOverCommands: Connections {
        target: SingleInstance

        function onCommandReceived(args) {
            root.handleArguments(args, false)
        }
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

    // Runs a stash action on the latest stash and always tells the user how it went. The command
    // itself also lands in the Activity list, because the stash controller reports it.
    function runStash(action, run) {
        let result = run()
        if (!result || !result.success) {
            notificationController.error(result?.errorMessage || `can't ${action} the latest stash`,
                                         `Stash ${action} failed`, 5000)
            return
        }

        let done = { "pop": "popped", "apply": "applied", "drop": "dropped" }[action] || action
        notificationController.success(`The latest stash was ${done}`, `Stash ${done}`, 4000)
    }
}
