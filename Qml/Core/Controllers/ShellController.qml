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

    readonly property string stashAction: {
        const argument = Qt.application.arguments.find(a => a.startsWith("--stash="))
        return argument ? argument.substring("--stash=".length) : ""
    }
    readonly property bool stashOnly: root.stashAction !== ""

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

        // Each command starts clean: options from an earlier command must not be seen again.
        root.arguments = parsed

        if (atStartup && root.stashOnly)
            return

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

        if (!atStartup)
            root.activateRequested()
    }

    // For --stash=<action>: opens the repository of --path for the controllers only (it is not
    // added to the app's repositories or recent list).
    // Returns { path, name } of the repository, or { error } with a message to show.
    function prepareStash() {
        const action = root.stashAction
        if (["create", "pop", "apply", "list"].indexOf(action) < 0)
            return { error: qsTr("Unknown stash action \"%1\"").arg(action) }

        const path = root.arguments["path"]
        if (!path || path === true)
            return { error: qsTr("No folder was given") }

        const normalized = repositoryController.appModel.fileIO.pathNormalizer(path)
        const opened = repositoryController.open(normalized)
        if (!opened.success)
            return { error: qsTr("%1 is not a Git repository").arg(path) }

        const parts = normalized.split("/").filter(part => part.length > 0)
        return { path: normalized, name: parts.length > 0 ? parts[parts.length - 1] : normalized }
    }
}
