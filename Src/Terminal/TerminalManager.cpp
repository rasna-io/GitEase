#include "TerminalManager.h"
#include "ShellSession.h"
#include <QSysInfo>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonObject>
#include <QJsonDocument>
#include <git2/index.h>

/**
 * @brief Returns the directory a repository's shell runs in: its working directory, or the
 *        repository itself when it is bare. Empty without a repository.
 */
static QString repositoryDirectory(git_repository *repo)
{
    if (!repo)
        return QString();

    if (const char *workdir = git_repository_workdir(repo))
        return QString::fromUtf8(workdir);

    return QString::fromUtf8(git_repository_path(repo));
}

/**
 * @brief Returns the first line of a file in the git directory, trimmed; empty when unreadable.
 */
static QString readGitFile(const QDir &gitDirectory, const QString &name)
{
    QFile file(gitDirectory.filePath(name));
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return QString();

    return QString::fromUtf8(file.readLine()).trimmed();
}

/**
 * @brief Returns the operation in progress in a git directory, empty when there is none.
 *
 * Read from the files git leaves in the git directory, in the order git's own prompt
 * (git-prompt.sh) checks them, so an operation started from a command line, from the embedded
 * terminal or from the application reads the same.
 */
static QString repositoryStateOf(const QString &gitDirectoryPath)
{
    if (gitDirectoryPath.isEmpty())
        return QString();

    const QDir gitDirectory(gitDirectoryPath);
    QString    state;
    QString    step;
    QString    total;

    if (gitDirectory.exists(QStringLiteral("rebase-merge"))) {
        state = QStringLiteral("REBASING");
        step  = readGitFile(gitDirectory, QStringLiteral("rebase-merge/msgnum"));
        total = readGitFile(gitDirectory, QStringLiteral("rebase-merge/end"));
    } else if (gitDirectory.exists(QStringLiteral("rebase-apply"))) {
        step  = readGitFile(gitDirectory, QStringLiteral("rebase-apply/next"));
        total = readGitFile(gitDirectory, QStringLiteral("rebase-apply/last"));

        if (gitDirectory.exists(QStringLiteral("rebase-apply/rebasing")))
            state = QStringLiteral("REBASING");
        else if (gitDirectory.exists(QStringLiteral("rebase-apply/applying")))
            state = QStringLiteral("AM");
        else
            state = QStringLiteral("AM/REBASE");
    } else if (gitDirectory.exists(QStringLiteral("MERGE_HEAD"))) {
        state = QStringLiteral("MERGING");
    } else if (gitDirectory.exists(QStringLiteral("CHERRY_PICK_HEAD"))) {
        state = QStringLiteral("CHERRY-PICKING");
    } else if (gitDirectory.exists(QStringLiteral("REVERT_HEAD"))) {
        state = QStringLiteral("REVERTING");
    } else if (const QString todo = readGitFile(gitDirectory, QStringLiteral("sequencer/todo"));
               !todo.isEmpty()) {
        // A multi-commit cherry-pick or revert stopped between two commits
        if (todo.startsWith(QLatin1String("p ")) || todo.startsWith(QLatin1String("pick ")))
            state = QStringLiteral("CHERRY-PICKING");
        else if (todo.startsWith(QLatin1String("revert ")))
            state = QStringLiteral("REVERTING");
    }

    if (state.isEmpty() && gitDirectory.exists(QStringLiteral("BISECT_LOG")))
        state = QStringLiteral("BISECTING");

    if (!state.isEmpty() && !step.isEmpty() && !total.isEmpty())
        state += QStringLiteral(" %1/%2").arg(step, total);

    return state;
}

/**
 * @brief Returns true when the index of a git directory still has unmerged paths.
 *
 * Reads the index file on its own, without a repository handle, so it never races a job running
 * on the repository's shared handle.
 */
static bool hasUnmergedPaths(const QString &gitDirectoryPath)
{
    if (gitDirectoryPath.isEmpty())
        return false;

    const QByteArray indexPath = QDir(gitDirectoryPath).filePath(QStringLiteral("index")).toUtf8();
    git_index       *index     = nullptr;
    if (git_index_open(&index, indexPath.constData()) != GIT_OK)
        return false;

    const bool conflicts = git_index_has_conflicts(index) != 0;
    git_index_free(index);
    return conflicts;
}

/**
 * @brief Appends "|CONFLICT" to a state while paths are unmerged, the way git's prompt does.
 *
 * A conflict can also stand alone, e.g. after a `git stash pop` that did not apply cleanly.
 */
static QString withConflictMarker(const QString &state, bool conflicts)
{
    if (!conflicts)
        return state;

    return state.isEmpty() ? QStringLiteral("CONFLICT") : state + QStringLiteral("|CONFLICT");
}

TerminalManager::TerminalManager(QObject *parent)
    : IGitController(parent)
{
    connect(this, &TerminalManager::currentRepoChanged, this, &TerminalManager::updateWorkingDirectory);
}

TerminalManager::~TerminalManager()
{
    qDeleteAll(m_sessions);
}

void TerminalManager::sendCommand(const QString &command)
{
    if(!command.startsWith("git")) {
        QJsonArray arr;
        QJsonObject obj;
        obj["text"] = "Only git commands are currently supported";
        obj["color"] = "#e6edf3";
        arr.append(obj);

        emit lineReceived(m_workingDirectory, QJsonDocument(arr).toJson(QJsonDocument::Compact));
        return;
    }

    sessionFor(m_workingDirectory)->sendCommand(command);
}

void TerminalManager::kill()
{
    if (ShellSession *session = currentSession())
        session->kill();
}

void TerminalManager::closeSession(Repository *repository)
{
    const QString directory = repositoryDirectory(repository ? repository->repo : nullptr);
    if (directory.isEmpty())
        return;

    if (ShellSession *session = m_sessions.value(directory))
        session->close();
}

ShellSession *TerminalManager::sessionFor(const QString &workingDirectory)
{
    if (ShellSession *session = m_sessions.value(workingDirectory))
        return session;

    auto *session = new ShellSession(workingDirectory, this);
    m_sessions.insert(workingDirectory, session);

    connect(session, &ShellSession::lineReceived, this, [this, workingDirectory](const QString &segmentsJson) {
        emit lineReceived(workingDirectory, segmentsJson);
    });
    connect(session, &ShellSession::commandStarted, this, [this, workingDirectory]() {
        emit commandStarted(workingDirectory);
    });
    connect(session, &ShellSession::commandFinished, this, [this, workingDirectory]() {
        if (workingDirectory == m_workingDirectory)
            refreshRepositoryState();

        emit commandFinished(workingDirectory);
    });
    connect(session, &ShellSession::gitStateChanged, this, [this, workingDirectory]() {
        emit gitStateChanged(workingDirectory);
    });

    // running and busy describe the current repository's session only
    connect(session, &ShellSession::runningChanged, this, [this, session]() {
        if (session == currentSession())
            emit runningChanged();
    });
    connect(session, &ShellSession::busyChanged, this, [this, session]() {
        if (session == currentSession())
            emit busyChanged();
    });

    connect(session, &ShellSession::closed, this, [this, session, workingDirectory]() {
        if (m_sessions.value(workingDirectory) == session)
            m_sessions.remove(workingDirectory);

        session->deleteLater();
    });

    return session;
}

ShellSession *TerminalManager::currentSession() const
{
    return m_sessions.value(m_workingDirectory);
}

QString TerminalManager::workingDirectory() const
{
    return m_workingDirectory;
}

bool TerminalManager::running() const
{
    const ShellSession *session = currentSession();
    return session && session->running();
}

bool TerminalManager::busy() const
{
    const ShellSession *session = currentSession();
    return session && session->busy();
}

QString TerminalManager::repositoryState() const
{
    return m_repositoryState;
}

void TerminalManager::setApplicationOperation(const QString &gitDirectory, const QString &state)
{
    m_applicationOperationDirectory = gitDirectory.isEmpty() ? QString() : QDir::cleanPath(gitDirectory);
    m_applicationOperation          = state;
    refreshRepositoryState();
}

void TerminalManager::refreshRepositoryState()
{
    // An operation the application drives itself names the step better than the files it leaves
    const bool applicationOperation = !m_applicationOperation.isEmpty()
                                      && !m_gitDirectory.isEmpty()
                                      && m_applicationOperationDirectory == QDir::cleanPath(m_gitDirectory);

    const QString state = withConflictMarker(applicationOperation ? m_applicationOperation
                                                                  : repositoryStateOf(m_gitDirectory),
                                             hasUnmergedPaths(m_gitDirectory));
    if (state == m_repositoryState)
        return;

    m_repositoryState = state;
    emit repositoryStateChanged();
}

void TerminalManager::updateWorkingDirectory()
{
    git_repository *repo = activeRepo();
    m_gitDirectory = repo ? QString::fromUtf8(git_repository_path(repo)) : QString();
    refreshRepositoryState();

    QString directory = repositoryDirectory(repo);
    if (directory.isEmpty())
        directory = QDir::homePath();

    if (directory == m_workingDirectory)
        return;

    m_workingDirectory = directory;
    emit workingDirectoryChanged();
    emit runningChanged();
    emit busyChanged();
}

QString TerminalManager::username() const
{
    return qEnvironmentVariable("USER", qEnvironmentVariable("USERNAME", "user"));
}

QString TerminalManager::hostname() const
{
    return QSysInfo::machineHostName();
}
