import QtQuick
import QtQuick.Window

import GitEase
import GitEase_Style

/*! ***********************************************************************************************
 * CommandResultWindow
 * Shows the result of a command in the app's ConfirmCommandDialog, in a window of its own, so it
 * can be shown while GitEase's main window is not (Explorer's "Stash Pop" / "Stash Apply").
 * Open it with showResult(); it closes together with the dialog. finished() tells whether
 * "Don't show this again" was ticked, however the dialog was closed.
 * ************************************************************************************************/
IWindow {
    id: root

    /* Signals
     * ****************************************************************************************/
    //! The action button (e.g. "Open in GitEase") was clicked.
    signal actionRequested()

    //! The dialog was closed (by any of its buttons, its X or Esc).
    signal finished(bool dontShowAgain)

    /* Object Properties
     * ****************************************************************************************/
    width:         dialog.width
    height:        dialog.height
    minimumWidth:  dialog.width
    maximumWidth:  dialog.width
    minimumHeight: dialog.height
    maximumHeight: dialog.height

    /* Children
     * ****************************************************************************************/
    ConfirmCommandDialog {
        id: dialog

        hostItem: root.contentItem
        dim: false

        onConfirmed: root.actionRequested()

        onClosed: {
            root.finished(dialog.checkboxChecked)
            root.close()
        }
    }

    /* Functions
     * ****************************************************************************************/
    /*!
     * options: { success, title, message, command, actionText, checkboxText }
     * actionText and checkboxText are optional; without actionText only "Close" is shown.
     */
    function showResult(options) {
        dialog.iconText        = options.success ? Style.icons.circleCheck : Style.icons.circleExclamation
        dialog.iconColor       = options.success ? Style.colors.notificationSuccessIcon : Style.colors.error
        dialog.cancelText      = qsTr("Close")
        dialog.confirmColor    = Style.colors.accent
        dialog.confirmVisible  = !!options.actionText
        dialog.checkboxText    = options.checkboxText || ""
        dialog.checkboxChecked = false

        root.title = options.title

        // Text first, so the window takes the dialog's final height before it is shown
        dialog.title   = options.title
        dialog.message = options.message
        dialog.command = options.command || ""

        root.show()
        dialog.ask(options.title, options.message, options.command || "", options.actionText || "", null)
    }
}
