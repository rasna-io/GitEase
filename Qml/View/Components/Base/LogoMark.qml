import QtQuick
import QtQuick.Shapes

/*! ***********************************************************************************************
 * LogoMark
 * The "G" of Res/Images/Logo.svg writing itself in, as used by BusyWaiter.
 * The mark is drawn in the SVG's own coordinates and scaled to fit the item. A faint copy of it
 * is the track; on top, a stroke runs along the centre line of the G (from the end of its upper
 * arm, round the ring, to the crossbar), draws the letter in, holds, then erases it from its
 * start. Only a dash offset and an opacity animate, so the paths are never rebuilt and the cost
 * per frame stays small.
 * ************************************************************************************************/

Item {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property color  color:        "#2563EB"
    property bool   running:      false
    property int    drawDuration: 700
    property int    holdDuration: 150
    property real   trackOpacity: 0.16

    //! 0 to 1 draws the G in, 1 to 2 erases it from its start.
    property real   progress:     0

    // The mark's box in the SVG.
    readonly property real viewX:      19.2
    readonly property real viewY:      8.3
    readonly property real viewWidth:  308.8
    readonly property real viewHeight: 354.0

    // The width of the G's band, the length of its centre line, and how far the arrow tip of
    // the crossbar reaches past the line's end.
    readonly property real bandWidth:  54.6
    readonly property real lineLength: 860.1
    readonly property real tipLength:  44.0

    // One dash covers the whole letter, in stroke-width units as dashPattern expects.
    readonly property real dashUnits:  (root.lineLength + root.tipLength) / root.bandWidth

    // The arrow tip fades in as the drawn end passes it, and out as the erased end does.
    readonly property real tipOpacity: {
        const total = root.lineLength + root.tipLength
        const reach = root.progress <= 1 ? root.progress * total
                                         : (root.progress - 1) * total
        const shown = Math.max(0, Math.min(1, (reach - root.lineLength) / root.tipLength))
        return root.progress <= 1 ? shown : 1 - shown
    }

    /* Object Properties
     * ****************************************************************************************/
    implicitWidth: 16
    implicitHeight: 16

    /* Children
     * ****************************************************************************************/
    Item {
        anchors.centerIn: parent
        width: root.viewWidth
        height: root.viewHeight
        scale: Math.min(root.width / root.viewWidth, root.height / root.viewHeight)

        // Track: the full mark, faint.
        Shape {
            x: -root.viewX
            y: -root.viewY
            width: root.viewX + root.viewWidth
            height: root.viewY + root.viewHeight
            opacity: root.trackOpacity
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: root.color
                strokeWidth: -1

                PathSvg {
                    path: "M327.97,157.97v98.84l-76.27,76.27c-38.88,38.88-101.9,38.88-140.78,0L33.51,255.67"
                          + "c-5.55-5.55-10.31-11.6-14.28-17.99v-104.79c3.97-6.39,8.73-12.44,14.28-17.99"
                          + "L110.92,37.48C149.79-1.4,212.82-1.4,251.7,37.48l39.63,39.63-37.59,37.6-40.52-40.53"
                          + "c-17.62-17.62-46.18-17.62-63.8,0l-75.58,75.58v71.04l75.58,75.58"
                          + "c17.62,17.62,46.18,17.62,63.8,0l60.15-60.16v-23.64h-102.01"
                          + "c-5.75,0-8.62-6.95-4.56-11.01l43.59-43.59h62.98s54.61-.01,54.61-.01Z"
                }
            }
        }

        // Stroke: the centre line of the G, revealed by one long dash.
        Shape {
            x: -root.viewX
            y: -root.viewY
            width: root.viewX + root.viewWidth
            height: root.viewY + root.viewHeight
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: "transparent"
                strokeColor: root.color
                strokeWidth: root.bandWidth
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.MiterJoin
                strokeStyle: ShapePath.DashLine
                dashPattern: [root.dashUnits, root.dashUnits]
                dashOffset: root.dashUnits * (1 - root.progress)

                PathSvg {
                    path: "M272.535,95.91 L232.4,55.81 A72.25,72.25 0 0 0 130.22,55.81"
                          + " L46.535,139.47 L46.535,231.1 L130.22,314.79"
                          + " A72.25,72.25 0 0 0 232.4,314.79 L300.67,246.52"
                          + " L300.67,185.28 L210.39,185.28"
                }
            }
        }

        // The arrow tip at the end of the crossbar, which a flat stroke end can't draw.
        Shape {
            x: -root.viewX
            y: -root.viewY
            width: root.viewX + root.viewWidth
            height: root.viewY + root.viewHeight
            opacity: root.tipOpacity
            visible: opacity > 0
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: root.color
                strokeWidth: -1

                PathSvg {
                    path: "M214,157.98 L210.39,157.98 L166.8,201.57"
                          + " C162.74,205.63 165.61,212.58 171.36,212.58 L214,212.58 Z"
                }
            }
        }
    }

    SequentialAnimation {
        running: root.running
        loops: Animation.Infinite

        NumberAnimation {
            target: root
            property: "progress"
            from: 0
            to: 1
            duration: root.drawDuration
            easing.type: Easing.InOutSine
        }
        PauseAnimation {
            duration: root.holdDuration
        }
        NumberAnimation {
            target: root
            property: "progress"
            from: 1
            to: 2
            duration: root.drawDuration
            easing.type: Easing.InOutSine
        }
        PauseAnimation {
            duration: root.holdDuration
        }
    }
}
