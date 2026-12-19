
import QtQuick

/*! ***********************************************************************************************
 * GeneralSettings
 * ************************************************************************************************/
QtObject {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property                string            defaultPath:              ""

    property                bool              showAvatar:               true

    property                bool              showStashNodes:           false

    property                bool              autoUpdate:               true    // Graph view

    property                int               chunkContextLines:        0

    property                int               chunkExpandLines:         10

    property                bool              alwaysAskRemote:      false

    //! Show the result of Explorer's "Stash Pop" / "Stash Apply" (failures are always shown)
    property                bool              showExplorerStashResult: true

    /* Functions
     * ****************************************************************************************/
    function serialize() {
        let data = {
            defaultPath: root.defaultPath,
            showAvatar: root.showAvatar,
            showStashNodes: root.showStashNodes,
            autoUpdate: root.autoUpdate,
            chunkContextLines: root.chunkContextLines,
            chunkExpandLines: root.chunkExpandLines,
            alwaysAskRemote: root.alwaysAskRemote,
            showExplorerStashResult: root.showExplorerStashResult
        }

        return data;
    }

    function deserialize(data : var) {
        root.defaultPath = data.defaultPath ?? ""
        root.showAvatar = data.showAvatar ?? true
        root.showStashNodes = data.showStashNodes ?? false
        root.autoUpdate = data.autoUpdate ?? true
        root.chunkContextLines = data.chunkContextLines ?? 0
        root.chunkExpandLines = data.chunkExpandLines ?? 10
        root.alwaysAskRemote = data.alwaysAskRemote ?? false
        root.showExplorerStashResult = data.showExplorerStashResult ?? true
    }
}

