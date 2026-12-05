#include "GitRepository.h"
#include "GitCommandText.h"
#include "GitResult.h"

#include <QDir>

#include <git2.h>




GitRepository::GitRepository(QObject *parent)
    : IGitController{parent}
{
    m_currentRepo = new Repository(this);
}

GitResult GitRepository::init(const QString &path)
{
    // Validate path
    if (path.isEmpty())
    {
        return GitResult(false, QVariant(), "Path cannot be empty");
    }

    // Convert path to UTF-8 for libgit2
    const QByteArray pathUtf8 = path.toUtf8();

    QDir dir(path);
    if (dir.exists())
    {
        git_repository *existing = nullptr;
        if (git_repository_open_ext(&existing, pathUtf8.constData(),
                                    GIT_REPOSITORY_OPEN_NO_SEARCH, nullptr) == 0)
        {
            git_repository_free(existing);
            return GitResult(false, QVariant(), "Already a Git repository");
        }
    }
    else if (!dir.mkpath("."))
    {
        return GitResult(false, QVariant(), "Can't create the folder");
    }

    // Initialize repository
    git_repository *created = nullptr;
    if (git_repository_init(&created, pathUtf8.constData(), 0) != 0)
    {
        const git_error *error = git_error_last();
        return GitResult(false, QVariant(),
                         error && error->message ? QString::fromUtf8(error->message)
                                                 : QStringLiteral("Failed to initialize repository"));
    }
    git_repository_free(created);

    GitResult opened = open(path);
    if (!opened.success())
        return opened;

    emitGitCommand(GitCommandText::init(path));

    return GitResult(true, path);
}

GitResult GitRepository::open(const QString &path)
{
    // Validate path
    if (path.isEmpty())
    {
        return GitResult(false, QVariant(), "Path cannot be empty");
    }

    // Check if directory exists
    QDir dir(path);
    if (!dir.exists())
    {
        return GitResult(false, QVariant(), "Directory does not exist");
    }

    Repository *newRepo = openDetached(path);

    if (!newRepo || !newRepo->repo)
    {
        return GitResult(false, QVariant(), "Failed to open repository");
    }

    newRepo->setParent(this);

    m_currentRepo = newRepo;

    // Store path and emit signal
    m_currentRepoPath = path;
    emit currentRepoChanged();
    emitGitCommand(QString("git -C %1 rev-parse --git-dir").arg(quoteCommandArg(path)));

    return GitResult(true, path);
}

Repository *GitRepository::openDetached(const QString &path)
{
    if (path.isEmpty())
    {
        return nullptr;
    }

    QDir dir(path);
    if (!dir.exists())
    {
        return nullptr;
    }

    Repository *repo = new Repository(this);
    QByteArray pathUtf8 = path.toUtf8();

    int result = git_repository_open(&repo->repo, pathUtf8.constData());

    if (result != 0)
    {
        delete repo;
        return nullptr;
    }

    git_repository_open(&repo->netRepo, pathUtf8.constData());

    return repo;
}

GitResult GitRepository::clone(const QString& url,
                               const QString& localPath)
{
    return cloneInternal(url, localPath, std::make_unique<GitSshAuth>());
}

GitResult GitRepository::clone(const QString& url,
                               const QString& localPath,
                               const QString& token)
{
    return cloneInternal(url, localPath, std::make_unique<GitHttpsAuth>(token));
}

GitResult GitRepository::cloneInternal(const QString& url,
                                       const QString& localPath,
                                       std::unique_ptr<IGitAuth> auth)
{
    if (url.isEmpty() || localPath.isEmpty())
        return GitResult(false, {}, "URL and local path cannot be empty");

    if (QDir(localPath).exists())
        return GitResult(false, {}, "Directory already exists");

#ifdef Q_OS_LINUX
    git_libgit2_opts(GIT_OPT_SET_SSL_CERT_LOCATIONS, "/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/certs");
#endif

    // SSH agent pre check
    if (auto sshAuth = dynamic_cast<GitSshAuth*>(auth.get()))
    {
        QString setupError = sshAuth->getSetupError();
        if (!setupError.isEmpty())
        {
            return GitResult(
                false,
                QVariant(),
                setupError
                );
        }
    }

    GitPayload payload {
        this,
        auth.get(),
        &m_cloneCancelRequested
    };

    auto progressCallback = [](const git_indexer_progress *stats, void *p) -> int {
        auto *data = static_cast<GitPayload*>(p);

        if (data->cancelFlag && data->cancelFlag->load()) {
            return -1;
        }

        if (stats->total_objects > 0) {
            int percent = static_cast<int>(
                (100.0 * stats->received_objects) / stats->total_objects
                );

            QMetaObject::invokeMethod(
                data->parentThread,
                "cloneProgress",
                Qt::QueuedConnection,
                Q_ARG(int, percent)
                );
        }
        return 0;
    };

    git_clone_options opts = GIT_CLONE_OPTIONS_INIT;
    opts.fetch_opts = GIT_FETCH_OPTIONS_INIT;

    opts.fetch_opts.callbacks.transfer_progress = progressCallback;
    opts.fetch_opts.callbacks.sideband_progress = [](const char *, int, void *p) -> int {
        auto *data = static_cast<GitPayload*>(p);
        return (data->cancelFlag && data->cancelFlag->load()) ? -1 : 0;
    };
    opts.fetch_opts.callbacks.payload = &payload;

    auth->apply(opts.fetch_opts);

    git_repository* repo = nullptr;
    int result = git_clone(
        &repo,
        url.toUtf8().constData(),
        localPath.toUtf8().constData(),
        &opts
        );

    emitGitCommand(GitCommandText::clone(url, localPath));

    if (result != 0 && m_cloneCancelRequested.load()) {
        // The directory did not exist when the clone started, so whatever is there is partial.
        QDir(localPath).removeRecursively();
        return GitResult(false, {}, "Clone cancelled");
    }

    if (result != 0) {
        const git_error *err = git_error_last();
        QString msg = err ? err->message : "Unknown git error";
        return GitResult(false, {}, msg);
    }

    git_repository_free(repo);
    m_currentRepoPath = localPath;

    return GitResult(true, localPath);
}

void GitRepository::cancelClone()
{
    m_cloneCancelRequested.store(true);
}

void GitRepository::resetCloneCancel()
{
    m_cloneCancelRequested.store(false);
}

GitResult GitRepository::close()
{
    if (!m_currentRepo)
    {
        return GitResult(false, QVariant(), "No repository open");
    }

    m_currentRepo->deleteLater();
    m_currentRepo = nullptr;
    m_currentRepoPath.clear();

    return GitResult(true);
}

GitResult GitRepository::closeRepository(Repository *repository)
{
    if (!repository)
    {
        return GitResult(false, QVariant(), "Repository handle is null");
    }

    if (repository == m_currentRepo)
    {
        return close();
    }

    repository->deleteLater();
    return GitResult(true);
}

int GitRepository::detectGitProtocol(const QString& url) const
{
    return static_cast<int>(GitProtocolDetector::detectProtocol(url));
}
