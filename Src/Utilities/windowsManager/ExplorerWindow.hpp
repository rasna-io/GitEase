#pragma once

#include <QList>
#include <QObject>
#include <QWindow>
#include <QtQmlIntegration>

class QJSEngine;
class QQmlEngine;

/*! ***********************************************************************************************
 * ExplorerWindow
 *
 * Keeps the window of an Explorer stash item (--stash=...) in front of the File Explorer window
 * it was started from, the way TortoiseGit shows its dialogs:
 *  - that Explorer window cannot be used while the stash window is open: no clicks and no new
 *    right-click menu. Clicking it brings the stash window forward instead.
 *  - the stash window always stays above that Explorer window.
 * It works like any Windows dialog: the stash window is owned by the Explorer window, and the
 * Explorer window is disabled until the stash window closes.
 *
 * A registry menu item cannot pass its Explorer window to the command, so it is the window in
 * front when GitEase starts (rememberForegroundExplorer(), first thing in main()). Only a File
 * Explorer window is used: a right-click on the desktop does not block anything.
 * Other systems have no Explorer: everything here does nothing there.
 * ************************************************************************************************/
class ExplorerWindow final : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    ~ExplorerWindow() override;

    //! The one object of this class, for main() and QML (see SingleInstance::instance()).
    static ExplorerWindow *instance();

    //! QML's factory: returns instance().
    static ExplorerWindow *create(QQmlEngine *engine, QJSEngine *scriptEngine);

    //! Remembers the File Explorer window that is in front right now, if it is one. Call it before
    //! any window of this process is shown.
    void rememberForegroundExplorer();

    //! Puts `window` over the remembered Explorer window and blocks that Explorer window until
    //! `window` closes. Call it right before showing the window: Windows must see the window
    //! become active while Explorer owns it, or a click on Explorer would not bring it forward.
    //! Does nothing when there is no remembered Explorer window.
    Q_INVOKABLE void blockWhileOpen(QWindow *window);

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    explicit ExplorerWindow(QObject *parent = nullptr);

    void setOwner(QWindow *window) const;

    //! `window` is closing or gone. The Explorer window is unblocked when no window is left.
    void release(QWindow *window, bool giveFocusBack);

    void unblock(bool giveFocusBack);

    static ExplorerWindow *s_instance;

    quintptr         m_explorer = 0;           //!< The Explorer window (HWND), or 0
    QWindow         *m_explorerWindow = nullptr; //!< The same window for Qt (a foreign window)
    QList<QWindow *> m_windows;                //!< Open over it; only compared once destroyed
    bool             m_blocked  = false;
};
