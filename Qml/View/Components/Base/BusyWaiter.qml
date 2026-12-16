import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

/*! ***********************************************************************************************
 * BusyWaiter
 * The app's busy indicator: the GitEase "G" mark writing itself in (see LogoMark), in the colour of
 * the open repository, or the theme accent when none is open.
 *  - Default: a panel overlay that fills its parent with the animated mark and a message.
 *  - compact: just the animated mark, sized like any item (16px by default), for buttons, rows and
 *    headers. It fades out while not running, like a BusyIndicator.
 * ************************************************************************************************/

Rectangle {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property alias  message:     messageText.text
    property bool   running:     true
    property bool   compact:     false
    property color  accentColor: Style.repositoryColor.a > 0 ? root.legibleColor(Style.repositoryColor)
                                                             : Style.colors.accent

    readonly property bool panelAnimating:   root.running && root.visible && !root.compact
    readonly property bool compactAnimating: root.running && root.visible && root.compact
    readonly property real compactSize:      Math.min(root.width, root.height)
    readonly property real trackBoost:       Style.theme === Style.Light ? 1.0 : 1.8

    /* Functions
     * ****************************************************************************************/
    //! Relative luminance of a colour, as WCAG defines it.
    function luminance(c) {
        const channel = v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    //! Repository colours range from pale yellows to deep blues. Darkens (on light backgrounds) or
    //! lightens (on dark ones) the colour, keeping its hue, until it has the 3:1 contrast with the
    //! theme's background that WCAG asks of graphics.
    function legibleColor(c) {
        const background = root.luminance(Style.colors.primaryBackground)
        const onLight = background > 0.5
        const limit = onLight ? (background + 0.05) / 3 - 0.05
                              : 3 * (background + 0.05) - 0.05
        const hue = Math.max(c.hslHue, 0)
        let lightness = c.hslLightness
        let result = Qt.hsla(hue, c.hslSaturation, lightness, 1)

        while (lightness > 0 && lightness < 1
               && (onLight ? root.luminance(result) > limit : root.luminance(result) < limit)) {
            lightness = Math.max(0, Math.min(1, lightness + (onLight ? -0.02 : 0.02)))
            result = Qt.hsla(hue, c.hslSaturation, lightness, 1)
        }
        return result
    }

    /* Object Properties
     * ****************************************************************************************/
    anchors.fill: root.compact ? undefined : parent
    implicitWidth: root.compact ? 16 : 0
    implicitHeight: root.compact ? 16 : 0
    color: root.compact ? "transparent" : Style.colors.primaryBackground
    z: root.compact ? 0 : 999
    opacity: !root.compact || root.running ? 1 : 0

    Behavior on opacity {
        enabled: root.compact

        NumberAnimation {
            duration: 150
        }
    }

    /* Children
     * ****************************************************************************************/

    // Compact: the mark alone, filling the item.
    Loader {
        anchors.centerIn: parent
        width: root.compactSize
        height: root.compactSize
        active: root.compact
        visible: root.compact

        sourceComponent: LogoMark {
            color: root.accentColor
            running: root.compactAnimating
            drawDuration: 650
            holdDuration: 120
            // Small marks get a stronger track so the letter still reads.
            trackOpacity: (root.compactSize < 24 ? 0.22 : 0.16) * root.trackBoost
        }
    }

    // Panel: the mark and message.
    Column {
        id: busyColumn
        anchors.centerIn: parent
        spacing: 16
        width: Math.min(parent.width, 360)
        visible: !root.compact

        Loader {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 72
            height: 72
            active: !root.compact

            sourceComponent: LogoMark {
                color: root.accentColor
                running: root.panelAnimating
                drawDuration: 950
                holdDuration: 220
                trackOpacity: 0.12 * root.trackBoost
            }
        }

        // Message text with animated dots
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 3

            Text {
                id: messageText
                text: "Loading"
                font.family: Style.fontTypes.inter
                font.pixelSize: Style.appFont.h3Pt
                font.weight: 400
                color: Style.colors.mutedText
            }

            Row {
                spacing: 2
                anchors.verticalCenter: parent.verticalCenter

                Repeater {
                    model: 3
                    delegate: Text {
                        text: "."
                        font.family: Style.fontTypes.inter
                        font.pixelSize: Style.appFont.h3Pt
                        color: Style.colors.mutedText

                        SequentialAnimation on opacity {
                            running: root.panelAnimating
                            loops: Animation.Infinite

                            PauseAnimation  {
                                duration: index * 220
                            }
                            NumberAnimation {
                                to: 1.0
                                duration: 300
                                easing.type: Easing.InOutSine
                            }
                            NumberAnimation {
                                to: 0.1
                                duration: 300
                                easing.type: Easing.InOutSine
                            }
                            PauseAnimation  {
                                duration: (2 - index) * 220
                            }
                        }
                    }
                }
            }
        }
    }
}
