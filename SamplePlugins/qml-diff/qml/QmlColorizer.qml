import QtQuick

import GitEase_Style

/*! ***********************************************************************************************
 * QmlColorizer
 * Loaded by the host for .qml files in the diff and commit file views. colorize() handles one
 * line; colorizeLines() handles a whole file so block comments span lines correctly.
 * Colours follow the app theme: Dark+ on the dark theme and Light+ on the light theme.
 * ************************************************************************************************/
Item {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    readonly property bool dark: Style.theme === Style.Theme.Dark

    readonly property var colors: root.dark
        ? ({ keyword: "#569CD6", type: "#4EC9B0", property: "#9CDCFE", string: "#CE9178",
             number: "#B5CEA8", comment: "#6A9955", handler: "#C586C0", builtin: "#DCDCAA" })
        : ({ keyword: "#0000FF", type: "#267F99", property: "#001080", string: "#A31515",
             number: "#098658", comment: "#008000", handler: "#AF00DB", builtin: "#795E26" })

    readonly property var keywords: [
        "import", "property", "signal", "function", "var", "let", "const",
        "if", "else", "for", "while", "do", "break", "continue", "return",
        "switch", "case", "default", "try", "catch", "finally", "throw",
        "new", "delete", "typeof", "instanceof", "in", "of",
        "true", "false", "null", "undefined", "this",
        "readonly", "required", "pragma", "as", "alias", "component", "enum"
    ]
    readonly property var valueTypes: [
        "int", "real", "double", "bool", "string", "url", "color", "date",
        "point", "rect", "size", "list", "variant"
    ]
    readonly property var builtins: [
        "console", "Math", "JSON", "Date", "Qt", "Object", "Array",
        "parseInt", "parseFloat", "isNaN"
    ]

    /* Object Properties
     * ****************************************************************************************/
    visible: false

    /* Functions
     * ****************************************************************************************/
    //! One line in isolation; a block comment opened on an earlier line is not known here.
    function colorize(text, filePath) {
        return root.colorizeLine(text || "", { inBlock: false })
    }

    //! Whole file, carrying block comments from line to line.
    function colorizeLines(lines, filePath) {
        const state = { inBlock: false }
        const out = []
        for (let i = 0; i < (lines || []).length; ++i)
            out.push(root.colorizeLine(lines[i] || "", state))
        return out
    }

    function colorizeLine(raw, state) {
        let out = ""
        let i = 0
        while (i < raw.length) {
            // Inside a block comment: up to and including "*/", or the rest of the line.
            if (state.inBlock) {
                const end = raw.indexOf("*/", i)
                const stop = end >= 0 ? end + 2 : raw.length
                out += root.paint(raw.substring(i, stop), root.colors.comment, false, true)
                state.inBlock = end < 0
                i = stop
                continue
            }

            const c = raw[i]
            const next = raw[i + 1] || ""

            if (c === "/" && next === "/") {
                out += root.paint(raw.substring(i), root.colors.comment, false, true)
                break
            }

            if (c === "/" && next === "*") {
                const end = raw.indexOf("*/", i + 2)
                const stop = end >= 0 ? end + 2 : raw.length
                out += root.paint(raw.substring(i, stop), root.colors.comment, false, true)
                state.inBlock = end < 0
                i = stop
                continue
            }

            if (c === '"' || c === "'" || c === "`") {
                let j = i + 1
                while (j < raw.length) {
                    if (raw[j] === "\\") {
                        j += 2
                        continue
                    }
                    if (raw[j++] === c)
                        break
                }
                out += root.paint(raw.substring(i, j), root.colors.string)
                i = j
                continue
            }

            if (/[A-Za-z_$]/.test(c)) {
                let k = i
                while (k < raw.length && /[A-Za-z0-9_$.]/.test(raw[k]))
                    ++k
                const word = raw.substring(i, k)
                out += root.paintWord(word, /^\s*:(?!:)/.test(raw.substring(k)))
                i = k
                continue
            }

            if (/[0-9]/.test(c) || (c === "." && /[0-9]/.test(next))) {
                let n = i
                while (n < raw.length && /[0-9a-fA-FxX.]/.test(raw[n]))
                    ++n
                out += root.paint(raw.substring(i, n), root.colors.number)
                i = n
                continue
            }

            out += root.escapeHtml(c)
            ++i
        }
        return out
    }

    //! \a word may be dotted (anchors.fill); \a beforeColon is true for "name:" bindings.
    function paintWord(word, beforeColon) {
        const base = word.split(".")[0]
        if (root.keywords.indexOf(base) >= 0)
            return root.paint(word, root.colors.keyword, true)
        if (root.valueTypes.indexOf(word) >= 0)
            return root.paint(word, root.colors.type)
        if (root.builtins.indexOf(base) >= 0)
            return root.paint(word, root.colors.builtin)
        if (/^on[A-Z]/.test(word))
            return root.paint(word, root.colors.handler)
        if (/^[A-Z]/.test(word))
            return root.paint(word, root.colors.type)
        if (beforeColon)
            return root.paint(word, root.colors.property)
        return root.escapeHtml(word)
    }

    function paint(text, color, bold, italic) {
        let html = '<font color="' + color + '">' + root.escapeHtml(text) + '</font>'
        if (italic)
            html = "<i>" + html + "</i>"
        if (bold)
            html = "<b>" + html + "</b>"
        return html
    }

    function escapeHtml(text) {
        return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                   .replace(/"/g, "&quot;").replace(/\t/g, "&nbsp;&nbsp;&nbsp;&nbsp;")
                   .replace(/ /g, "&nbsp;").replace(/\r/g, "")
    }
}
