import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

/*! ***********************************************************************************************
 * Terminal
 * Embedded shell panel, built on DetachablePanel for its shared header/minimize/detach behavior.
 * Each repository working directory keeps its own session, restored when switching back to it,
 * and its own shell process, so a command running in one repository never blocks another.
 * ************************************************************************************************/
DetachablePanel {
    id: root

    /* Inline Components
     * ****************************************************************************************/
    component TerminalSession: QtObject {
        property ListModel output:        ListModel {}
        property ListModel history:       ListModel {}
        property int       historyCursor: -1
        property string    draft:         ""
    }

    component PromptLabel: Row {
        property string gitState: ""

        Text {
            text: root.prompt
            color: Style.colors.terminalUserAndHost
            font.family: Style.fontTypes.jetBrainsMono
            font.pixelSize: root.fontSize
            font.bold: true
        }

        Text {
            text: root.currentPath
            color: Style.colors.terminalWorkDir
            font.family: Style.fontTypes.jetBrainsMono
            font.pixelSize: root.fontSize
            font.bold: true
        }

        Text {
            readonly property bool   conflict:  parent.gitState === "CONFLICT" || parent.gitState.endsWith("|CONFLICT")
            readonly property string operation: conflict ? parent.gitState.replace(/\|?CONFLICT$/, "")
                                                         : parent.gitState

            visible: parent.gitState !== ""
            textFormat: Text.StyledText
            text: "&nbsp;(" + operation
                  + (conflict ? (operation !== "" ? "|" : "")
                                + "<font color=\"" + Style.colors.terminalAnsiRed + "\">CONFLICT</font>"
                              : "")
                  + ")"
            color: Style.colors.terminalGitState
            font.family: Style.fontTypes.jetBrainsMono
            font.pixelSize: root.fontSize
            font.bold: true
        }

        Text {
            text: "$ "
            color: Style.colors.terminalWorkDir
            font.family: Style.fontTypes.jetBrainsMono
            font.pixelSize: root.fontSize
            font.bold: true
        }
    }

    /* Property Declarations
     * ****************************************************************************************/
    property var                sessions: ({})
    property TerminalSession    activeSession: null
    property int                fontSize: 13
    property TerminalController terminalController: null
    property string             currentPath: root.terminalController?.workingDirectory ?? ""
    property string             gitState: root.terminalController?.repositoryState ?? ""
    property string             prompt: terminalController ? terminalController.username + "@" + terminalController.hostname + ":"
                                : "user@host:~$ "
    property bool               commandRunning: root.terminalController?.busy ?? false

    /* Object Properties
     * ****************************************************************************************/
    title: qsTr("Terminal")
    icon: Style.icons.terminal

    onTerminalControllerChanged: root.showSession(root.terminalController?.workingDirectory ?? "")
    Component.onCompleted:       root.showSession(root.terminalController?.workingDirectory ?? "")

    /* Functions
     * ****************************************************************************************/
    function sessionFor(key) {
        let session = root.sessions[key]
        if (!session) {
            session = sessionComponent.createObject(root)
            root.sessions[key] = session
        }

        return session
    }

    function showSession(key) {
        const session = root.sessionFor(key)

        if (session === root.activeSession)
            return

        if (root.activeSession)
            root.activeSession.draft = cmdTextInput.text

        root.activeSession = session
        cmdTextInput.text = session.draft
    }

    /* Children
     * ****************************************************************************************/
    Component {
        id: sessionComponent
        TerminalSession {}
    }

    Connections {
        target: root.terminalController

        // Lines come from every repository's shell, not only the one on screen
        function onLineReceived(workingDirectory, segmentsJson) {
            root.sessionFor(workingDirectory).output.append({ segments: JSON.parse(segmentsJson)})
        }

        function onWorkingDirectoryChanged() {
            root.showSession(root.terminalController.workingDirectory)
        }
    }

    Connections {
        target: root
        function onIsMinimizedChanged() {
            if (!root.isMinimized)
                cmdTextInput.forceActiveFocus()
        }
    }

    //! Maps the ANSI colors emitted by the backend (dark-theme hex values) to the theme palette
    function resolveColor(c) {
        switch (String(c).toLowerCase()) {
        case "":        return Style.colors.terminalCommand
        case "#e6edf3": return Style.colors.terminalCommand
        case "#f44747": return Style.colors.terminalAnsiRed
        case "#89d185": return Style.colors.terminalAnsiGreen
        case "#dcdcaa": return Style.colors.terminalAnsiYellow
        case "#569cd6": return Style.colors.terminalAnsiBlue
        case "#c586c0": return Style.colors.terminalAnsiMagenta
        case "#4ec9b0": return Style.colors.terminalAnsiCyan
        case "#d4d4d4": return Style.colors.terminalAnsiWhite
        default:        return c
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Style.colors.terminalBackground
        radius: 5
        clip: true

        Flickable {
            id: flickable
            anchors {
                fill: parent
                margins: 10
                rightMargin: 14
            }
            contentHeight: contentColumn.implicitHeight
            clip: true

            ScrollBar.vertical: ScrollBar {
                id: vScrollBar
                policy: ScrollBar.AsNeeded
            }

            onContentHeightChanged: contentY = Math.max(0, contentHeight - height)

            Column {
                id: contentColumn
                width: flickable.width
                spacing: 2

                // Output rows
                Repeater {
                    model: root.activeSession ? root.activeSession.output : null
                    delegate: Row {
                        width: contentColumn.width
                        spacing: 0

                        property var rowSegments: model.segments
                        property var rowText: model.text
                        property var rowGitState: model.gitState

                        // Row showing the entered command, not visible for the outputs of the command
                        Row {
                            visible: rowSegments.count === 0

                            PromptLabel {
                                gitState: rowGitState ?? ""
                            }

                            TextEdit {
                                width: implicitWidth
                                text: rowText
                                color: Style.colors.terminalCommand
                                font.family: Style.fontTypes.jetBrainsMono
                                font.pixelSize: root.fontSize
                                wrapMode: TextEdit.WrapAnywhere
                                readOnly: true
                            }
                        }

                        Repeater {
                            model: rowSegments

                            delegate: TextEdit {
                                text: model.text
                                color: root.resolveColor(model.color)
                                font.family: Style.fontTypes.jetBrainsMono
                                font.pixelSize: root.fontSize
                                wrapMode: TextEdit.WrapAnywhere
                                readOnly: true
                            }
                        }
                    }
                }

                // Input row
                RowLayout {
                    width: contentColumn.width
                    spacing: 0

                    PromptLabel {
                        id: promptLabel
                        gitState: root.gitState
                        visible: !root.commandRunning
                    }

                    // Busy waiter, showing while command is running
                    Item {
                        visible: root.commandRunning
                        Layout.fillWidth: true
                        Layout.preferredHeight: 20

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Repeater {
                                model: 3
                                delegate: Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    color: Style.colors.terminalUserAndHost
                                    anchors.verticalCenter: parent.verticalCenter

                                    SequentialAnimation on opacity {
                                        running: root.commandRunning
                                        loops: Animation.Infinite
                                        NumberAnimation { to: 0.2; duration: 400 }
                                        NumberAnimation { to: 1.0; duration: 400 }
                                        PauseAnimation { duration: index * 150 }
                                    }
                                }
                            }
                        }
                    }

                    TextInput {
                        id: cmdTextInput
                        Layout.fillWidth: true
                        color: Style.colors.terminalCommand
                        font.family: Style.fontTypes.jetBrainsMono
                        font.pixelSize: root.fontSize
                        cursorVisible: true
                        selectByMouse: true
                        focus: true
                        wrapMode: TextInput.WrapAnywhere
                        visible: !root.commandRunning

                        Keys.onReturnPressed: {
                            if (text.trim() === "") return

                            const session = root.activeSession

                            if (text.trim() === "clear") {
                                session.output.clear()
                                cmdTextInput.text = ""
                                return
                            }

                            session.output.append({
                                segments: [],
                                text: cmdTextInput.text,
                                gitState: root.gitState
                            })

                            root.terminalController.sendCommand(text)

                            session.history.append({ text: cmdTextInput.text })
                            cmdTextInput.text = ""
                            session.historyCursor = -1
                        }

                        Keys.onTabPressed: {
                            // TODO
                            return
                        }

                        Keys.onUpPressed: {
                            const session = root.activeSession
                            if (session.history.count === 0) return
                            if (session.historyCursor < session.history.count - 1)
                                session.historyCursor++
                            cmdTextInput.text = session.history.get(session.history.count - 1 - session.historyCursor).text
                        }

                        Keys.onDownPressed: {
                            const session = root.activeSession
                            if (session.historyCursor <= 0) {
                                session.historyCursor = -1
                                cmdTextInput.text = ""
                                return
                            }
                            session.historyCursor--
                            cmdTextInput.text = session.history.get(session.history.count - 1 - session.historyCursor).text
                        }
                    }
                }
            }
        }
        Item {
            anchors.fill: parent

            TapHandler {
                onTapped: function(eventPoint, button) {
                    if (tapCount === 1 && cmdTextInput.visible)
                        cmdTextInput.forceActiveFocus()
                }
            }
        }
    }
}
