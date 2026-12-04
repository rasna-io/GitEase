#include "ExplorerWindow.hpp"

#include <QCoreApplication>
#include <QDebug>
#include <QEvent>
#include <QFileInfo>
#include <QJSEngine>
#include <QPointer>
#include <QTimer>
#include <QWindow>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace {

#ifdef Q_OS_WIN

// The Explorer window disabled right now. If GitEase crashes, it is enabled again here, so the
// user is not left with an Explorer window that ignores every click.
HWND                         s_blockedExplorer = nullptr;
LPTOP_LEVEL_EXCEPTION_FILTER s_previousFilter  = nullptr;
bool                         s_filterInstalled = false;

LONG WINAPI unblockOnCrash(EXCEPTION_POINTERS *info)
{
    if (s_blockedExplorer)
        EnableWindow(s_blockedExplorer, TRUE);

    return s_previousFilter ? s_previousFilter(info) : EXCEPTION_CONTINUE_SEARCH;
}

// A File Explorer window: its class, and explorer.exe as its process. Not the desktop (Progman,
// WorkerW), which must never be disabled.
bool isFileExplorerWindow(HWND hwnd)
{
    if (!hwnd || !IsWindow(hwnd))
        return false;

    wchar_t className[64] = {};
    if (GetClassNameW(hwnd, className, 64) == 0 || wcscmp(className, L"CabinetWClass") != 0)
        return false;

    DWORD processId = 0;
    GetWindowThreadProcessId(hwnd, &processId);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, processId);
    if (!process)
        return false;

    wchar_t path[MAX_PATH] = {};
    DWORD size = MAX_PATH;
    const bool found = QueryFullProcessImageNameW(process, 0, path, &size);
    CloseHandle(process);

    return found && QFileInfo(QString::fromWCharArray(path, int(size))).fileName()
                            .compare(QLatin1String("explorer.exe"), Qt::CaseInsensitive) == 0;
}

#endif

} // namespace

ExplorerWindow *ExplorerWindow::s_instance = nullptr;

ExplorerWindow::ExplorerWindow(QObject *parent)
    : QObject(parent)
{
    if (QCoreApplication::instance()) {
        connect(QCoreApplication::instance(), &QCoreApplication::aboutToQuit,
                this, [this]() { unblock(true); });
    }
}

ExplorerWindow::~ExplorerWindow()
{
    unblock(false);

    // Only Qt's handle for Explorer's window: deleting it leaves the real window alone.
    delete m_explorerWindow;

    if (s_instance == this)
        s_instance = nullptr;
}

ExplorerWindow *ExplorerWindow::instance()
{
    if (!s_instance)
        s_instance = new ExplorerWindow;

    return s_instance;
}

ExplorerWindow *ExplorerWindow::create(QQmlEngine *, QJSEngine *)
{
    QJSEngine::setObjectOwnership(instance(), QJSEngine::CppOwnership);
    return instance();
}

void ExplorerWindow::rememberForegroundExplorer()
{
#ifdef Q_OS_WIN
    const HWND foreground = GetForegroundWindow();
    m_explorer = isFileExplorerWindow(foreground) ? reinterpret_cast<quintptr>(foreground) : 0;
#endif
}

void ExplorerWindow::blockWhileOpen(QWindow *window)
{
#ifdef Q_OS_WIN
    const HWND explorer = reinterpret_cast<HWND>(m_explorer);
    if (!window || m_windows.contains(window))
        return;

    if (!explorer || !IsWindow(explorer)) {
        return;
    }

    m_windows.append(window);
    window->installEventFilter(this);
    connect(window, &QObject::destroyed, this, [this, window]() { release(window, true); });

    // Qt makes a window's transient parent its owner when it shows it, before the window becomes
    // active, so Windows takes it as Explorer's dialog: a click on Explorer brings it forward.
    if (!m_explorerWindow)
        m_explorerWindow = QWindow::fromWinId(m_explorer);
    window->setTransientParent(m_explorerWindow);

    if (!m_blocked) {
        m_blocked = true;
        s_blockedExplorer = explorer;
        if (!s_filterInstalled) {
            // Installed after the Logger's filter, which it calls in turn
            s_previousFilter = SetUnhandledExceptionFilter(&unblockOnCrash);
            s_filterInstalled = true;
        }
        EnableWindow(explorer, FALSE);
    }

#else
    Q_UNUSED(window)
#endif
}

bool ExplorerWindow::eventFilter(QObject *watched, QEvent *event)
{
    auto *window = qobject_cast<QWindow *>(watched);
    if (window && m_windows.contains(window)) {
        switch (event->type()) {
        case QEvent::Show: {
            // In case Qt did not make Explorer the owner, do it once the window is shown.
            QPointer<QWindow> shown(window);
            QTimer::singleShot(0, this, [this, shown]() {
                if (shown && m_windows.contains(shown.data()))
                    setOwner(shown);
            });
            break;
        }
        case QEvent::Close:
            // Before the window hides, like a Windows dialog: then Windows hands the focus back
            // to the Explorer window, not to some other application.
            release(window, false);
            break;
        case QEvent::Hide:
            release(window, true);
            break;
        default:
            break;
        }
    }

    return QObject::eventFilter(watched, event);
}

void ExplorerWindow::setOwner(QWindow *window) const
{
#ifdef Q_OS_WIN
    const HWND explorer = reinterpret_cast<HWND>(m_explorer);
    const HWND hwnd = reinterpret_cast<HWND>(window->winId());
    if (hwnd && explorer && GetWindow(hwnd, GW_OWNER) != explorer) {
        SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(explorer));
    }
#else
    Q_UNUSED(window)
#endif
}

void ExplorerWindow::release(QWindow *window, bool giveFocusBack)
{
    // `window` may already be destroyed: it is only compared here.
    if (!m_windows.removeOne(window))
        return;

    if (m_windows.isEmpty())
        unblock(giveFocusBack);
}

void ExplorerWindow::unblock(bool giveFocusBack)
{
#ifdef Q_OS_WIN
    if (!m_blocked)
        return;

    m_blocked = false;
    s_blockedExplorer = nullptr;

    const HWND explorer = reinterpret_cast<HWND>(m_explorer);
    if (!IsWindow(explorer))
        return;

    EnableWindow(explorer, TRUE);

    // The window is already gone: give the focus back to Explorer unless the user moved on to
    // another application.
    if (giveFocusBack) {
        const HWND foreground = GetForegroundWindow();
        DWORD processId = 0;
        if (foreground)
            GetWindowThreadProcessId(foreground, &processId);
        if (!foreground || processId == GetCurrentProcessId())
            SetForegroundWindow(explorer);
    }
#else
    Q_UNUSED(giveFocusBack)
#endif
}
