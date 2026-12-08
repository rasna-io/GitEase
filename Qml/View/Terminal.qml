import QtQuick
import QtQuick.Controls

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
    //! The output line holding the current selection, copied by Ctrl+C in the command line
    property TextEdit           outputSelection: null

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

    function escapeHtml(text) {
        return String(text ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;")
                                 .replace(/>/g, "&gt;").replace(/"/g, "&quot;")
    }

    function span(text, color) {
        return "<span style=\"color:" + color + "\">" + root.escapeHtml(text) + "</span>"
    }

    //! One terminal line as rich text, so it wraps inside the panel as a single block.
    //! pre-wrap keeps the spacing of git's output (indentation, aligned columns).
    function lineHtml(inner) {
        return "<div style=\"white-space:pre-wrap\">" + inner + "</div>"
    }

    //! user@host:path (STATE)$ - the git state shows only while an operation is in progress
    function promptHtml(gitState) {
        let html = root.span(root.prompt, Style.colors.terminalUserAndHost)
                 + root.span(root.currentPath, Style.colors.terminalWorkDir)

        if (gitState) {
            const conflict  = gitState === "CONFLICT" || gitState.endsWith("|CONFLICT")
            const operation = conflict ? gitState.replace(/\|?CONFLICT$/, "") : gitState

            html += root.span(" (" + operation + (conflict && operation !== "" ? "|" : ""),
                              Style.colors.terminalGitState)
            if (conflict)
                html += root.span("CONFLICT", Style.colors.terminalAnsiRed)
            html += root.span(")", Style.colors.terminalGitState)
        }

        return "<b>" + html + root.span("$ ", Style.colors.terminalWorkDir) + "</b>"
    }

    function segmentsHtml(segments) {
        let html = ""
        for (let i = 0; i < segments.count; ++i) {
            const segment = segments.get(i)
            html += root.span(segment.text, root.resolveColor(segment.color))
        }

        return html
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
                    // A command line (prompt and the command typed) or a line of its output
                    delegate: TextEdit {
                        id: outputLine

                        width: contentColumn.width
                        textFormat: TextEdit.RichText
                        text: root.lineHtml(model.segments.count === 0
                                            ? root.promptHtml(model.gitState ?? "")
                                              + root.span(model.text ?? "", Style.colors.terminalCommand)
                                            : root.segmentsHtml(model.segments))
                        color: Style.colors.terminalCommand
                        font.family: Style.fontTypes.jetBrainsMono
                        font.pixelSize: root.fontSize
                        wrapMode: TextEdit.WrapAnywhere
                        readOnly: true
                        selectByMouse: true
                        // Typing always goes to the command line; Ctrl+C there copies a selection made here
                        activeFocusOnPress: false
                        persistentSelection: true

                        onSelectedTextChanged: {
                            if (outputLine.selectedText === "")
                                return

                            // One selection at a time, as in a console
                            if (root.outputSelection && root.outputSelection !== outputLine)
                                root.outputSelection.deselect()
                            root.outputSelection = outputLine
                        }
                    }
                }

                // Input row, laid out like a console: the prompt wraps like any other line, the
                // command starts right after it and wraps back to the left edge
                Item {
                    id: inputRow

                    //! Where the prompt's text ends, re-read whenever its layout can change
                    readonly property rect promptEnd: {
                        promptEdit.width
                        promptEdit.text
                        promptEdit.contentHeight
                        return promptEdit.positionToRectangle(promptEdit.length)
                    }
                    //! False when not even a character fits after the prompt: the command then
                    //! starts on the next line
                    readonly property bool commandAfterPrompt: inputRow.width - inputRow.promptEnd.x >= root.fontSize

                    width: contentColumn.width
                    height: root.commandRunning ? 20 : Math.max(promptEdit.height, cmdTextInput.y + cmdTextInput.height)

                    TextEdit {
                        id: promptEdit
                        width: parent.width
                        visible: !root.commandRunning
                        textFormat: TextEdit.RichText
                        text: root.lineHtml(root.promptHtml(root.gitState))
                        font.family: Style.fontTypes.jetBrainsMono
                        font.pixelSize: root.fontSize
                        wrapMode: TextEdit.WrapAnywhere
                        readOnly: true
                        selectByMouse: false
                        activeFocusOnPress: false
                    }

                    // Busy waiter, showing while command is running
                    Item {
                        visible: root.commandRunning
                        anchors.fill: parent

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

                    // As wide as the terminal and laid over the prompt's last line; only its first
                    // line is indented past the prompt, so the lines it wraps onto start at the edge
                    TextEdit {
                        id: cmdTextInput

                        function showText(value) {
                            cmdTextInput.text = value
                            cmdTextInput.cursorPosition = cmdTextInput.length
                        }

                        function runCommand() {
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

                        y: inputRow.commandAfterPrompt ? inputRow.promptEnd.y : promptEdit.height
                        width: inputRow.width
                        textFormat: TextEdit.PlainText
                        color: Style.colors.terminalCommand
                        font.family: Style.fontTypes.jetBrainsMono
                        font.pixelSize: root.fontSize
                        cursorVisible: true
                        selectByMouse: true
                        focus: true
                        wrapMode: TextEdit.WrapAnywhere
                        visible: !root.commandRunning

                        // A command is one line: a pasted line break becomes a space
                        onTextChanged: {
                            if (!/[\r\n\u2029]/.test(cmdTextInput.text))
                                return

                            const position = cmdTextInput.cursorPosition
                            cmdTextInput.text = cmdTextInput.text.replace(/\r\n|[\r\n\u2029]/g, " ")
                            cmdTextInput.cursorPosition = Math.min(position, cmdTextInput.length)
                        }

                        FirstLineIndent {
                            document: cmdTextInput.textDocument
                            indent: inputRow.commandAfterPrompt ? inputRow.promptEnd.x : 0
                        }

                        Keys.onPressed: function(event) {
                            if (event.matches(StandardKey.Copy) && cmdTextInput.selectedText === ""
                                    && root.outputSelection && root.outputSelection.selectedText !== "") {
                                root.outputSelection.copy()
                                event.accepted = true
                            }
                        }

                        Keys.onReturnPressed: cmdTextInput.runCommand()
                        Keys.onEnterPressed:  cmdTextInput.runCommand()

                        Keys.onTabPressed: {
                            // TODO
                            return
                        }

                        Keys.onUpPressed: {
                            const session = root.activeSession
                            if (session.history.count === 0) return
                            if (session.historyCursor < session.history.count - 1)
                                session.historyCursor++
                            cmdTextInput.showText(session.history.get(session.history.count - 1 - session.historyCursor).text)
                        }

                        Keys.onDownPressed: {
                            const session = root.activeSession
                            if (session.historyCursor <= 0) {
                                session.historyCursor = -1
                                cmdTextInput.text = ""
                                return
                            }
                            session.historyCursor--
                            cmdTextInput.showText(session.history.get(session.history.count - 1 - session.historyCursor).text)
                        }
                    }
                }
            }
        }
        // A click anywhere in the terminal puts the caret in the command line. The press then goes
        // on to what is under it, so a click in the command line still places the caret there and
        // the output stays selectable.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton

            onPressed: function(mouse) {
                if (cmdTextInput.visible)
                    cmdTextInput.forceActiveFocus()

                mouse.accepted = false
            }
        }
    }
}
