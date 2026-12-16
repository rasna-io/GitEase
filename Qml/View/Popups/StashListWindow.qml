import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import GitEase
import GitEase_Style
import GitEase_Style_Impl

/*! ***********************************************************************************************
 * StashListWindow
 * The app's Stashes dock in a window of its own, for Explorer's "Stash List…": every stash of the
 * folder, its diff, and Pop / Apply / Drop (Drop asks first, as in the app), plus Create Stash.
 * ************************************************************************************************/
IWindow {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property UiSession       session:        null
    property UiSessionPopups popups:         null
    property string          repositoryName: ""

    /* Object Properties
     * ****************************************************************************************/
    title: qsTr("Stashes - %1").arg(root.repositoryName)
    width: 520
    height: 620
    minimumWidth: 420
    minimumHeight: 360
    cornerRadius: 6

    /* Children
     * ****************************************************************************************/
    // In the app the utility panel reloads the docks; here the window does it after every change
    Connections {
        target: root.session ? root.session.gitStateNotifier : null

        function onRepositoryChanged() {
            stashDock.reload()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Style.colors.primaryBackground
        radius: root.backgroundRadius
        clip: true
        border.color: Style.colors.primaryBorder
        border.width: root.backgroundBorderWidth

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Style.dp(3)
            spacing: 0

            StashPopupHeader {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.topMargin: 6

                windowController: root.windowController

                title:    qsTr("Stashes")
                metaText: root.repositoryName

                onCloseRequested: root.close()
            }

            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 8
                clip: true
                contentHeight: stashDock.height
                boundsBehavior: Flickable.StopAtBounds

                StashManagerDock {
                    id: stashDock
                    width: parent.width
                    collapsed: false

                    stashController:        root.session ? root.session.stashController : null
                    commitController:       root.session ? root.session.commitController : null
                    statusController:       root.session ? root.session.statusController : null
                    notificationController: root.session ? root.session.notificationController : null
                    addStashPopup:          root.popups ? root.popups.addStashPopup : null
                    manageStashPopup:       root.popups ? root.popups.manageStashPopup : null
                }
            }
        }
    }
}
