#pragma once

#include <QObject>
#include <QStringList>
#include <QtQmlIntegration>

#include <memory>
#include <optional>

class KDSingleApplication;
class QJSEngine;
class QQmlEngine;
class QTimer;

/*! ***********************************************************************************************
 * SingleInstance
 *
 * Explorer's right-click actions use the GitEase that is already running; double-clicking the
 * app always opens a new window.
 *
 *  - KDSingleApplication (KDAB, Ext/kdsingleapplication) does the low-level part: a per-user,
 *    per-session lock file picks the *main instance*, and a local socket carries messages to it.
 *  - A launch with --path=... (a right-click action) that finds a main instance sends it its
 *    arguments and exits. The main instance emits commandReceived() and ShellController handles
 *    the command like its own start-up arguments.
 *  - Every other launch (double-click, or --new-window when a repository is dragged out of the
 *    rail) opens its own window. If no main instance exists, it becomes the main instance.
 *  - When the main instance closes or crashes, another open window takes over the role: it
 *    tries every few seconds, and at once when the user switches to it. So right-click actions
 *    keep landing in a window that is already open.
 *
 * Commands that arrive before QML is ready are kept and delivered by markReady().
 * ************************************************************************************************/
class SingleInstance final : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    ~SingleInstance() override;

    //! The one object of this class. main() and QML both get it from here. The constructor is
    //! private on purpose: with a public one QML would build a second, separate object.
    static SingleInstance *instance();

    //! QML's factory: returns instance().
    static SingleInstance *create(QQmlEngine *engine, QJSEngine *scriptEngine);

    //! True for a launch that asked for its own window (--new-window).
    static bool newWindowRequested(const QStringList &arguments);

    //! True for a launch from Explorer's stash items (--stash=<create|pop|apply|list>). It neither
    //! hands its command over nor becomes the main instance, so later right-click commands do not
    //! end up in a process that only shows a stash window. See ExplorerWindow for how its window
    //! stays in front of the Explorer window it came from.
    static bool stashWindowRequested(const QStringList &arguments);

    //! True for a launch that should be handed to a running instance: it carries --path=... and
    //! did not ask for its own window. A plain launch (double-click) is never handed over.
    static bool wantsForwarding(const QStringList &arguments);

    //! The message one launch sends to the main instance: the arguments as JSON.
    static QByteArray encodeCommand(const QStringList &arguments);

    //! Reads a message from another launch. Returns nothing when it is not a valid command.
    static std::optional<QStringList> decodeCommand(const QByteArray &message);

    //! Called once from main(), before any window exists, with the application's arguments.
    //! Returns true when the command was handed to the running main instance: the caller must
    //! then exit without opening a window. Otherwise this process runs normally, either as the
    //! main instance or as a window that takes over the role later.
    bool handOverOrStart(const QStringList &arguments);

    bool isMainInstance() const;

    //! QML is ready for commands: deliver everything that arrived so far.
    Q_INVOKABLE void markReady();

    //! Opens a repository in GitEase, on a page (e.g. "committing"), the same way an Explorer
    //! right-click command does: in the running GitEase if there is one.
    Q_INVOKABLE void openInGitEase(const QString &path, const QString &page);

signals:
    //! Arguments (without the executable path) of a launch that was handed to this instance.
    void commandReceived(const QStringList &arguments);

private:
    explicit SingleInstance(QObject *parent = nullptr);

    static std::unique_ptr<KDSingleApplication> makeSingleApplication();

    void becomeMainInstance(std::unique_ptr<KDSingleApplication> singleApplication);
    void startTakeOverAttempts();
    void tryTakeOver();
    void releaseMainInstance();

    void onMessageReceived(const QByteArray &message);

    static SingleInstance *s_instance;

    //! Set only while this process is the main instance.
    std::unique_ptr<KDSingleApplication> m_singleApplication;
    QTimer *m_takeOverTimer = nullptr;
    bool m_quitting = false;

    bool m_ready = false;
    QList<QStringList> m_pending;
};
