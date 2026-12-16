#include "GitStatus.h"
#include "GitCommandText.h"
#include "GitDiff.h"
#include "GitFileStatus.h"
#include <QDir>
#include <QFile>
#include <git2.h>
#include <string>
#include <unordered_map>

namespace {

//! Marks a diff result whose file has no text form, so callers show the binary state.
const QString kBinaryDiffMessage = QStringLiteral("binary");

//! Whether libgit2 flagged the diff's single delta as binary (set while the patch is built).
bool diffHasBinaryDelta(git_diff *diff)
{
    if (!diff || git_diff_num_deltas(diff) == 0)
        return false;

    const git_diff_delta *delta = git_diff_get_delta(diff, 0);
    return delta
        && ((delta->flags & GIT_DIFF_FLAG_BINARY)
            || (delta->old_file.flags & GIT_DIFF_FLAG_BINARY)
            || (delta->new_file.flags & GIT_DIFF_FLAG_BINARY));
}

//! Whether a working-tree file looks binary, judged from its first bytes as git does.
bool isWorkdirFileBinary(git_repository *repo, const QString &filePath)
{
    const char *workdir = git_repository_workdir(repo);
    if (!workdir)
        return false;

    QFile file(QDir(QString::fromUtf8(workdir)).filePath(filePath));
    if (!file.open(QIODevice::ReadOnly))
        return false;

    const QByteArray head = file.read(8000);
    return git_blob_data_is_binary(head.constData(), static_cast<size_t>(head.size())) != 0;
}

} // namespace

GitStatus::GitStatus(QObject *parent)
    : IGitController{parent}
{}

GitResult GitStatus::stageFile(const QString &filePath, bool isDeleted)
{
    if (filePath.isEmpty())
        return GitResult(false, QVariant(), "File path cannot be empty");

    GitResult result = addToIndex(filePath, isDeleted);  // Stage the file
    if (result.success()) {
        emitGitCommand(QString("git add -- %1").arg(quoteCommandArg(filePath)));
    }

    return result;
}


GitResult GitStatus::unstageFile(const QString &filePath)
{
    if (filePath.isEmpty())
        return GitResult(false, QVariant(), "File path cannot be empty");

    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    // Get the HEAD commit to use as the reset source
    git_object *head_obj = nullptr;
    int error = git_revparse_single(&head_obj, activeRepo(), "HEAD");
    if (error != GIT_OK) {
        // If there is no HEAD (empty repo), we just remove the path from the index
        GitResult removeResult = addToIndex(filePath, true);
        if (removeResult.success()) {
            emitGitCommand(QString("git rm --cached -- %1").arg(quoteCommandArg(filePath)));
        }
        return removeResult;
    }

    QByteArray pathUtf8 = filePath.toUtf8();
    char* paths[] = { pathUtf8.data() };
    git_strarray array = { paths, 1 };

    // Reset the Index entry for this path to match the HEAD version
    error = git_reset_default(activeRepo(), head_obj, &array);
    git_object_free(head_obj);

    if (error != GIT_OK) {
        return GitResult(false, QVariant(), "Failed to reset index for file.");
    }

    emitGitCommand(QString("git reset HEAD -- %1").arg(quoteCommandArg(filePath)));

    return GitResult(true, filePath, "File unstaged successfully.");
}

GitResult GitStatus::stageAll(bool includeUntrackedFiles)
{
    if(!m_currentRepo || !activeRepo()) {
        return GitResult(false, QVariant(), "No repository available.");
    }

    git_status_options opts = GIT_STATUS_OPTIONS_INIT;
    opts.show  = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
    opts.flags = GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS;

    if(includeUntrackedFiles) {
        opts.flags |= GIT_STATUS_OPT_INCLUDE_UNTRACKED;
    }

    git_status_list *statusListRaw = nullptr;
    if(git_status_list_new(&statusListRaw, activeRepo(), &opts) != GIT_OK || !statusListRaw) {
        return GitResult(false, QVariant(), "Failed to read the repository status");
    }

    std::unique_ptr<git_status_list, decltype(&git_status_list_free)> statusList(statusListRaw, git_status_list_free);

    git_index *indexRaw = nullptr;
    if(git_repository_index(&indexRaw, activeRepo()) != GIT_OK || !indexRaw) {
        return GitResult(false, QVariant(), "Failed to get repository index");
    }

    UniqueIndex index(indexRaw);

    const char *workdir = git_repository_workdir(activeRepo());
    const QDir workdirDir(workdir ? QString::fromUtf8(workdir) : QString());

    const unsigned int unstagedMask = GIT_STATUS_WT_NEW | GIT_STATUS_WT_MODIFIED | GIT_STATUS_WT_DELETED |
                                      GIT_STATUS_WT_RENAMED | GIT_STATUS_WT_TYPECHANGE | GIT_STATUS_CONFLICTED;

    QStringList stagedFiles;
    QStringList failedFiles;

    const size_t entryCount = git_status_list_entrycount(statusList.get());
    for(size_t i = 0; i < entryCount; ++i) {
        const git_status_entry *entry = git_status_byindex(statusList.get(), i);
        if(!entry || !(entry->status & unstagedMask)) {
            continue;
        }

        const git_diff_delta *delta = entry->index_to_workdir ? entry->index_to_workdir : entry->head_to_index;
        if(!delta || !delta->new_file.path) {
            continue;
        }

        const QString path = QString::fromUtf8(delta->new_file.path);

        // A conflicted file whose working copy is gone is resolved as a deletion
        bool remove = entry->status & GIT_STATUS_WT_DELETED;
        if(!remove && (entry->status & GIT_STATUS_CONFLICTED)) {
            remove = !workdirDir.exists(path);
        }

        const int result = remove ? git_index_remove_bypath(index.get(), delta->new_file.path)
                                  : git_index_add_bypath(index.get(), delta->new_file.path);

        if(result == GIT_OK) {
            stagedFiles.append(path);
        } else {
            failedFiles.append(path);
        }
    }

    if(git_index_write(index.get()) != GIT_OK) {
        return GitResult(false, QVariant(), "Failed to write changes to disk");
    }

    emitGitCommand(includeUntrackedFiles ? "git add -A" : "git add -u");

    QVariantMap resultData;
    resultData["count"] = int(stagedFiles.size());
    resultData["files"] = stagedFiles;
    resultData["failedFiles"] = failedFiles;

    if(!failedFiles.isEmpty()) {
        return GitResult(false, resultData, QString("Failed to stage %1 file(s)").arg(failedFiles.size()));
    }

    return GitResult(true, resultData, "All files staged successfully.");
}

GitResult GitStatus::unstageAll()
{
    if(!m_currentRepo || !activeRepo()) {
        return GitResult(false, QVariant(), "No repository available.");
    }

    if(git_repository_head_unborn(activeRepo()) == 1) {
        git_index *indexRaw = nullptr;
        if(git_repository_index(&indexRaw, activeRepo()) != GIT_OK || !indexRaw) {
            return GitResult(false, QVariant(), "Failed to get repository index");
        }

        UniqueIndex index(indexRaw);

        const int count = int(git_index_entrycount(index.get()));

        if(git_index_clear(index.get()) != GIT_OK || git_index_write(index.get()) != GIT_OK) {
            git_index_read(index.get(), true);
            return GitResult(false, QVariant(), "Failed to write changes to disk");
        }

        emitGitCommand("git rm --cached -r .");

        return GitResult(true, count, "All files unstaged successfully.");
    }

    git_status_options opts = GIT_STATUS_OPTIONS_INIT;
    opts.show  = GIT_STATUS_SHOW_INDEX_ONLY;
    opts.flags = 0;

    git_status_list *statusListRaw = nullptr;
    if(git_status_list_new(&statusListRaw, activeRepo(), &opts) != GIT_OK || !statusListRaw) {
        return GitResult(false, QVariant(), "Failed to read the repository status");
    }

    std::unique_ptr<git_status_list, decltype(&git_status_list_free)> statusList(statusListRaw, git_status_list_free);

    const unsigned int stagedMask = GIT_STATUS_INDEX_NEW | GIT_STATUS_INDEX_MODIFIED | GIT_STATUS_INDEX_DELETED |
                                    GIT_STATUS_INDEX_RENAMED | GIT_STATUS_INDEX_TYPECHANGE;

    QStringList paths;

    const size_t entryCount = git_status_list_entrycount(statusList.get());
    for(size_t i = 0; i < entryCount; ++i) {
        const git_status_entry *entry = git_status_byindex(statusList.get(), i);
        if(!entry || !(entry->status & stagedMask) || !entry->head_to_index) {
            continue;
        }

        // A staged rename also leaves its old path in HEAD but not in the index
        if(entry->head_to_index->old_file.path) {
            paths.append(QString::fromUtf8(entry->head_to_index->old_file.path));
        }

        if(entry->head_to_index->new_file.path) {
            paths.append(QString::fromUtf8(entry->head_to_index->new_file.path));
        }
    }

    paths.removeDuplicates();

    if(paths.isEmpty()) {
        return GitResult(true, 0, "Nothing to unstage.");
    }

    GitResult resetResult = resetIndexToHead(paths);
    if(!resetResult.success()) {
        return resetResult;
    }

    emitGitCommand("git reset");

    return GitResult(true, int(paths.size()), "All files unstaged successfully.");
}


GitResult GitStatus::status()
{
    return status(true);
}

GitResult GitStatus::status(bool withLineStats)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available. Please open a repository first.");

    QList<GitFileStatus> fileInfos;

    git_status_options opts = GIT_STATUS_OPTIONS_INIT;
    opts.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
    opts.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS | GIT_STATUS_OPT_UPDATE_INDEX;

    git_status_list *status_list = nullptr;
    git_diff *diff = nullptr;

    if (git_status_list_new(&status_list, activeRepo(), &opts) != 0 || !status_list)
        return GitResult(true, QVariant::fromValue(fileInfos));

    std::unordered_map<std::string, size_t> deltaIndexByPath;

    if (withLineStats) {
        git_diff_options diffOpts = GIT_DIFF_OPTIONS_INIT;
        // SHOW_UNTRACKED_CONTENT is required for git_patch_line_stats() to count
        // lines on untracked files; without it, additions stay 0 in File Changes.
        diffOpts.flags |= GIT_DIFF_INCLUDE_UNTRACKED
                       | GIT_DIFF_RECURSE_UNTRACKED_DIRS
                       | GIT_DIFF_SHOW_UNTRACKED_CONTENT;

        git_diff_index_to_workdir(&diff, activeRepo(), nullptr, &diffOpts);

        const size_t numDeltas = diff ? git_diff_num_deltas(diff) : 0;
        deltaIndexByPath.reserve(numDeltas);

        for (size_t j = 0; j < numDeltas; j++) {
            const git_diff_delta *delta = git_diff_get_delta(diff, j);
            if (delta && delta->new_file.path)
                deltaIndexByPath.emplace(delta->new_file.path, j);  // the first delta of a path wins
        }
    }

    const size_t entryCount = git_status_list_entrycount(status_list);
    fileInfos.reserve(static_cast<qsizetype>(entryCount));

    for (size_t i = 0; i < entryCount; i++) {

        const git_status_entry *entry = git_status_byindex(status_list, i);
        if (!entry) continue;

        const char *entryPath = nullptr;
        if (entry->head_to_index && entry->head_to_index->new_file.path)
            entryPath = entry->head_to_index->new_file.path;
        else if (entry->index_to_workdir && entry->index_to_workdir->new_file.path)
            entryPath = entry->index_to_workdir->new_file.path;

        int add = 0, del = 0;
        const git_diff_delta *matched = nullptr;

        if (!withLineStats) {
            matched = entry->index_to_workdir ? entry->index_to_workdir : entry->head_to_index;
        } else if (diff && entryPath) {
            const auto found = deltaIndexByPath.find(entryPath);

            if (found != deltaIndexByPath.end()) {
                matched = git_diff_get_delta(diff, found->second);

                git_patch *patch = nullptr;
                size_t a = 0, d = 0;

                if (git_patch_from_diff(&patch, diff, found->second) == GIT_OK && patch) {
                    git_patch_line_stats(nullptr, &a, &d, patch);
                    git_patch_free(patch);
                }

                add = static_cast<int>(a);
                del = static_cast<int>(d);
            }
        }

        if (!matched)
            matched = entry->index_to_workdir ? entry->index_to_workdir : entry->head_to_index;

        GitFileStatus::DeltaStatus deltaStatus = GitFileStatus::UNMODIFIED;
        if (matched) {
            deltaStatus = static_cast<GitFileStatus::DeltaStatus>(matched->status);
        } else if (entry->status & GIT_STATUS_WT_NEW) {
            deltaStatus = GitFileStatus::UNTRACKED;
        } else if (entry->status & GIT_STATUS_INDEX_NEW) {
            deltaStatus = GitFileStatus::ADDED;
        } else if (entry->status & (GIT_STATUS_WT_DELETED | GIT_STATUS_INDEX_DELETED)) {
            deltaStatus = GitFileStatus::DELETED;
        } else if (entry->status & (GIT_STATUS_WT_RENAMED | GIT_STATUS_INDEX_RENAMED)) {
            deltaStatus = GitFileStatus::RENAMED;
        } else if (entry->status & GIT_STATUS_CONFLICTED) {
            deltaStatus = GitFileStatus::CONFLICTED;
        } else if (entry->status & (GIT_STATUS_WT_MODIFIED | GIT_STATUS_INDEX_MODIFIED
                                    | GIT_STATUS_WT_TYPECHANGE | GIT_STATUS_INDEX_TYPECHANGE)) {
            deltaStatus = GitFileStatus::MODIFIED;
        }

        const bool isBinary = matched
            && ((matched->flags & GIT_DIFF_FLAG_BINARY)
                || (matched->old_file.flags & GIT_DIFF_FLAG_BINARY)
                || (matched->new_file.flags & GIT_DIFF_FLAG_BINARY));

        fileInfos.append(GitFileStatus(entry, add, del, deltaStatus, isBinary));
    }

    git_status_list_free(status_list);
    if (diff) git_diff_free(diff);

    emitGitCommand("git status --short");

    return GitResult(true, QVariant::fromValue(fileInfos));
}

bool GitStatus::hasUncommittedChanges()
{
    if (!m_currentRepo || !activeRepo())
        return false;

    // No flags: untracked and ignored files are left out
    git_status_options opts = GIT_STATUS_OPTIONS_INIT;
    opts.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;

    git_status_list *statusList = nullptr;
    if (git_status_list_new(&statusList, activeRepo(), &opts) != GIT_OK || !statusList)
        return false;

    const bool dirty = git_status_list_entrycount(statusList) > 0;
    git_status_list_free(statusList);
    return dirty;
}

QString GitStatus::getHeadHash()
{
    if (!m_currentRepo || !activeRepo())
        return QString();

    git_reference *head_ref = nullptr;
    // Get the HEAD reference (points to a branch or a specific commit)
    int error = git_repository_head(&head_ref, activeRepo());

    if (error != GIT_OK) {
        return QString();
    }

    // Get the OID (Object ID) from the reference
    const git_oid *oid = git_reference_target(head_ref);
    if (!oid) {
        git_reference_free(head_ref);
        return QString();
    }

    // Convert OID to hex string
    char oid_str[GIT_OID_HEXSZ + 1];
    git_oid_tostr(oid_str, sizeof(oid_str), oid);

    QString hash = QString::fromLatin1(oid_str);

    git_reference_free(head_ref);
    emitGitCommand("git rev-parse HEAD");
    return hash;
}

GitResult GitStatus::getStagedFiles()
{
    GitResult statusResult = status();
    if (!statusResult.success()) {
        return GitResult(false, QVariant(), statusResult.errorMessage());
    }

    int stagedCount = 0;
    QList<GitFileStatus> files = statusResult.data().value<QList<GitFileStatus>>();
    QList<GitFileStatus> stagedFiles;

    for (const GitFileStatus& file : files) {
        if (file.isStaged()) {
            stagedFiles.append(file);
        }
    }
    emitGitCommand("git diff --name-only --cached");
    return GitResult(true, QVariant::fromValue(stagedFiles), "All files unstaged successfully.");
}


GitResult GitStatus::addToIndex(const QString& filePath, bool isRemove)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository found");

    git_index *index = nullptr;
    int result = git_repository_index(&index,  activeRepo());
    if (result != GIT_OK)
        return GitResult(false, QVariant(), "Failed to get repository index");

    if (!isRemove && isUnmerged(filePath)) {
        const char* workdir = git_repository_workdir(activeRepo());
        isRemove = workdir && !QFile::exists(QDir(QString::fromUtf8(workdir)).filePath(filePath));
    }

    QByteArray filePathUtf8 = filePath.toUtf8();
    result = isRemove ? git_index_remove_bypath(index, filePathUtf8.constData())
                      : git_index_add_bypath(index, filePathUtf8.constData());

    if (result != GIT_OK) {
        git_index_free(index);
        return GitResult(false, QVariant(), QString("Failed to update index for file: %1").arg(filePath));
    }

    result = git_index_write(index);
    git_index_free(index);

    if (result != GIT_OK)
        return GitResult(false, QVariant(), "Failed to write changes to disk");

    return GitResult(true, filePath, "File staged/unstaged successfully");
}

GitResult GitStatus::removeFromIndex(const QStringList &paths)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    if (paths.isEmpty())
        return GitResult(true, 0);

    git_index *index = nullptr;
    if (git_repository_index(&index, activeRepo()) != GIT_OK || !index)
        return GitResult(false, QVariant(), "Failed to get repository index");

    for (const QString &raw : paths) {
        QString path = raw;
        while (path.endsWith('/'))
            path.chop(1);

        if (path.isEmpty())
            continue;

        const QByteArray utf8 = path.toUtf8();

        // A folder leaves with everything below it, a file is one entry; neither is an error
        // when nothing matches (--ignore-unmatch).
        git_index_remove_directory(index, utf8.constData(), 0);

        const int result = git_index_remove_bypath(index, utf8.constData());
        if (result != GIT_OK && result != GIT_ENOTFOUND) {
            git_index_free(index);
            return GitResult(false, QVariant(), QString("Failed to remove %1 from the index").arg(path));
        }
    }

    const int written = git_index_write(index);
    git_index_free(index);

    if (written != GIT_OK)
        return GitResult(false, QVariant(), "Failed to write changes to disk");

    emitGitCommand(GitCommandText::removeFromIndex(paths));

    return GitResult(true, int(paths.size()));
}

GitResult GitStatus::getDiff(const QString &filePath)
{
    QList<GitDiff> result;

    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available. Please open a repository first.");


    git_diff* diff = nullptr;
    git_diff_options opts = GIT_DIFF_OPTIONS_INIT;

    opts.flags |= GIT_DIFF_PATIENCE | GIT_DIFF_INDENT_HEURISTIC | GIT_DIFF_MINIMAL;
    // Untracked files are skipped by index-to-workdir diffs unless explicitly requested
    opts.flags |= GIT_DIFF_INCLUDE_UNTRACKED | GIT_DIFF_RECURSE_UNTRACKED_DIRS
                | GIT_DIFF_SHOW_UNTRACKED_CONTENT | GIT_DIFF_DISABLE_PATHSPEC_MATCH;

    // every single line of the file that isn't changed as a 'Context' line.
    opts.context_lines = 100000;
    opts.interhunk_lines = 100000;

    QByteArray pathBytes = filePath.toUtf8();
    char* path = const_cast<char*>(pathBytes.constData());
    opts.pathspec.strings = &path;
    opts.pathspec.count = 1;

    // This compares the Staging Area (Index) to the Local File (Workdir)
    const bool unmerged = isUnmerged(filePath);
    bool isBinary = false;
    int error = GIT_OK;
    if (unmerged) {
        git_object* headTree = nullptr;
        error = git_revparse_single(&headTree, activeRepo(), "HEAD^{tree}");
        if (error == GIT_OK) {
            error = git_diff_tree_to_workdir(&diff, activeRepo(),
                                             reinterpret_cast<git_tree*>(headTree), &opts);
            git_object_free(headTree);
        }
    } else {
        error = git_diff_index_to_workdir(&diff, activeRepo(), nullptr, &opts);
    }

    if (error == 0) {
        struct RawLine { char origin; int old_no; int new_no; QString content; };
        std::vector<RawLine> rawLines;

        git_diff_print(diff, GIT_DIFF_FORMAT_PATCH, [](
                                                        const git_diff_delta*, const git_diff_hunk*, const git_diff_line *line, void *payload) -> int {
            auto *vec = static_cast<std::vector<RawLine>*>(payload);

            if (line->origin == GIT_DIFF_LINE_CONTEXT ||
                line->origin == GIT_DIFF_LINE_ADDITION ||
                line->origin == GIT_DIFF_LINE_DELETION) {

                QString content = QString::fromUtf8(line->content, line->content_len);
                content.remove('\n').remove('\r');
                vec->push_back({line->origin, line->old_lineno, line->new_lineno, content});
            }
            return 0;
        }, &rawLines);

        for (size_t i = 0; i < rawLines.size(); ++i) {

            if (rawLines[i].origin == GIT_DIFF_LINE_DELETION &&
                (i + 1) < rawLines.size() &&
                rawLines[i+1].origin == GIT_DIFF_LINE_ADDITION) {

                result.append(GitDiff(GitDiff::Modified, rawLines[i].old_no, rawLines[i+1].new_no,
                                      rawLines[i].content, rawLines[i+1].content));
                i++;
            }
            else if (rawLines[i].origin == GIT_DIFF_LINE_DELETION) {
                result.append(GitDiff(GitDiff::Deleted, rawLines[i].old_no, -1, rawLines[i].content));
            }
            else if (rawLines[i].origin == GIT_DIFF_LINE_ADDITION) {
                result.append(GitDiff(GitDiff::Added, -1, rawLines[i].new_no, rawLines[i].content));
            }
            else {
                result.append(GitDiff(GitDiff::Context, rawLines[i].old_no, rawLines[i].new_no, rawLines[i].content));
            }
        }

        isBinary = diffHasBinaryDelta(diff);
    }

    if (result.isEmpty() && !isBinary)
        isBinary = isWorkdirFileBinary(activeRepo(), filePath);

    if (unmerged && result.isEmpty() && !isBinary) {
        std::vector<QString> lines = readWorkdirLines(activeRepo(), filePath);
        if (!lines.empty() && lines.back().isEmpty())
            lines.pop_back();

        for (int i = 0; i < static_cast<int>(lines.size()); ++i)
            result.append(GitDiff(GitDiff::Context, i + 1, i + 1, lines[static_cast<size_t>(i)]));
    }

    if (diff)
        git_diff_free(diff);

    // libgit2 may yield no patch for an untracked file; show its whole content as additions
    if (result.isEmpty() && !isBinary) {
        uint32_t mode = 0;
        if (!getIndexBlob(activeRepo(), filePath, &mode)) {
            std::vector<QString> lines = readWorkdirLines(activeRepo(), filePath);
            if (!lines.empty() && lines.back().isEmpty())
                lines.pop_back(); // trailing newline, not a real line
            for (size_t i = 0; i < lines.size(); ++i)
                result.append(GitDiff(GitDiff::Added, -1, static_cast<int>(i) + 1, lines[i]));
        }
    }

    emitGitCommand(QString(unmerged ? "git diff HEAD -- %1" : "git diff -- %1").arg(quoteCommandArg(filePath)));

    return GitResult(true, QVariant::fromValue(result), isBinary ? kBinaryDiffMessage : QString());
}

GitResult GitStatus::getDiff(const QString &oldCommitHash, const QString &newCommitHash, const QString &filePath)
{
    QList<GitDiff> result;
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available. Please open a repository first.");

    // Retrieve the commit objects for old and new commits
    git_object *oldCommitObj = nullptr;
    git_object *newCommitObj = nullptr;
    git_tree *oldTree = nullptr;
    git_tree *newTree = nullptr;
    git_diff *diff = nullptr;

    bool isInitialCommit = oldCommitHash.isEmpty();

    int resultCode = 0;
    if (!isInitialCommit) {
        resultCode = git_revparse_single(&oldCommitObj,  activeRepo(), oldCommitHash.toUtf8().constData());
        if (resultCode != 0)
            return GitResult(false, QVariant(), "Failed to retrieve the old commit.");
    }

    // Parse the new commit object using the commit hash
    resultCode = git_revparse_single(&newCommitObj,  activeRepo(), newCommitHash.toUtf8().constData());
    if (resultCode != 0) {
        git_object_free(oldCommitObj);
        return GitResult(false, QVariant(), "Failed to retrieve the new commit.");
    }

    // Retrieve the trees for both commits (i.e., the snapshots of the commit's file system)
    // For initial commit, oldTree remains nullptr
    if (!isInitialCommit) {
        resultCode = git_commit_tree(&oldTree, reinterpret_cast<git_commit*>(oldCommitObj));
        if (resultCode != 0) {
            git_object_free(oldCommitObj);
            git_object_free(newCommitObj);
            return GitResult(false, QVariant(), "Failed to retrieve tree for the old commit.");
        }
    }

    resultCode = git_commit_tree(&newTree, reinterpret_cast<git_commit*>(newCommitObj));
    if (resultCode != 0) {
        git_tree_free(oldTree);
        git_object_free(oldCommitObj);
        git_object_free(newCommitObj);
        return GitResult(false, QVariant(), "Failed to retrieve trees for the commits.");
    }

    // Set up diff options
    git_diff_options opts = GIT_DIFF_OPTIONS_INIT;
    opts.flags |= GIT_DIFF_PATIENCE | GIT_DIFF_INDENT_HEURISTIC | GIT_DIFF_MINIMAL;

    QByteArray pathBytes = filePath.toUtf8();
    char* path = const_cast<char*>(pathBytes.constData());
    opts.pathspec.strings = &path;
    opts.pathspec.count = 1;

    // Create the diff between the two trees
    resultCode = git_diff_tree_to_tree(&diff,  activeRepo(), oldTree, newTree, &opts);
    if (resultCode != 0) {
        git_tree_free(oldTree);
        git_tree_free(newTree);
        git_object_free(oldCommitObj);
        git_object_free(newCommitObj);
        return GitResult(false, QVariant(), "Failed to create diff between the commits.");
    }

    // Process the diff and convert it to GitDiff objects
    std::vector<GitDiff> rawLines;
    git_diff_print(diff, GIT_DIFF_FORMAT_PATCH, [](const git_diff_delta*, const git_diff_hunk*, const git_diff_line *line, void *payload) -> int {
        auto *vec = static_cast<std::vector<GitDiff>*>(payload);
        if (line->origin == GIT_DIFF_LINE_CONTEXT ||
            line->origin == GIT_DIFF_LINE_ADDITION ||
            line->origin == GIT_DIFF_LINE_DELETION) {

            QString content = QString::fromUtf8(line->content, line->content_len);
            content.remove('\n').remove('\r');

            GitDiff::DiffType type;
            if (line->origin == GIT_DIFF_LINE_ADDITION) {
                type = GitDiff::Added;
            } else if (line->origin == GIT_DIFF_LINE_DELETION) {
                type = GitDiff::Deleted;
            } else {
                type = GitDiff::Context;
            }

            vec->push_back(GitDiff(type, line->old_lineno, line->new_lineno, content));
        }
        return 0;
    }, &rawLines);

    // Convert the diff lines to QVariantList
    for (const auto& diffLine : rawLines) {
        result.append(diffLine);
    }

    // Clean up
    git_diff_free(diff);
    git_tree_free(oldTree);
    git_tree_free(newTree);
    git_object_free(oldCommitObj);
    git_object_free(newCommitObj);

    emitGitCommand(QString("git diff %1 %2 -- %3")
                       .arg(quoteCommandArg(oldCommitHash),
                            quoteCommandArg(newCommitHash),
                            quoteCommandArg(filePath)));

    // Return the result with the diff lines
    return GitResult(true, QVariant::fromValue(result), "Commit diff retrieved successfully.");
}

GitResult GitStatus::getWorkingDirectoryDiff(const QString &headCommitHash, const QString &filePath)
{
    QList<GitDiff> result;

    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available. Please open a repository first.");

    git_object *headObj = nullptr;
    git_tree *headTree = nullptr;
    git_diff *diff = nullptr;

    int rc = git_revparse_single(&headObj, activeRepo(), headCommitHash.toUtf8().constData());
    if (rc != GIT_OK)
        return GitResult(false, QVariant(), "Failed to retrieve HEAD commit.");

    rc = git_commit_tree(&headTree, reinterpret_cast<git_commit*>(headObj));
    if (rc != GIT_OK) {
        git_object_free(headObj);
        return GitResult(false, QVariant(), "Failed to retrieve HEAD tree.");
    }

    git_diff_options opts = GIT_DIFF_OPTIONS_INIT;
    // SHOW_UNTRACKED_CONTENT is required so DiffView gets lines for new untracked files.
    opts.flags |= GIT_DIFF_INCLUDE_UNTRACKED |
                  GIT_DIFF_RECURSE_UNTRACKED_DIRS |
                  GIT_DIFF_SHOW_UNTRACKED_CONTENT |
                  GIT_DIFF_PATIENCE |
                  GIT_DIFF_INDENT_HEURISTIC;

    QByteArray pathBytes = filePath.toUtf8();
    char* path = const_cast<char*>(pathBytes.constData());
    opts.pathspec.strings = &path;
    opts.pathspec.count = 1;

    rc = git_diff_tree_to_workdir_with_index(
        &diff,
        activeRepo(),
        headTree,
        &opts
        );

    if (rc != GIT_OK) {
        git_tree_free(headTree);
        git_object_free(headObj);
        return GitResult(false, QVariant(), "Failed to create working directory diff.");
    }

    std::vector<GitDiff> rawLines;

    git_diff_print(diff, GIT_DIFF_FORMAT_PATCH,
                   [](const git_diff_delta*, const git_diff_hunk*, const git_diff_line *line, void *payload) -> int {

                       auto *vec = static_cast<std::vector<GitDiff>*>(payload);

                       if (line->origin == GIT_DIFF_LINE_CONTEXT ||
                           line->origin == GIT_DIFF_LINE_ADDITION ||
                           line->origin == GIT_DIFF_LINE_DELETION) {

                           QString content = QString::fromUtf8(line->content, line->content_len);
                           content.remove('\n').remove('\r');

                           GitDiff::DiffType type;

                           if (line->origin == GIT_DIFF_LINE_ADDITION)
                               type = GitDiff::Added;
                           else if (line->origin == GIT_DIFF_LINE_DELETION)
                               type = GitDiff::Deleted;
                           else
                               type = GitDiff::Context;

                           vec->push_back(GitDiff(type, line->old_lineno, line->new_lineno, content));
                       }

                       return 0;
                   },
                   &rawLines
                   );

    for (const auto &line : rawLines)
        result.append(line);

    bool isBinary = diffHasBinaryDelta(diff);

    git_diff_free(diff);
    git_tree_free(headTree);
    git_object_free(headObj);

    if (result.isEmpty() && !isBinary)
        isBinary = isWorkdirFileBinary(activeRepo(), filePath);

    // Same fallback as getDiff(): libgit2 can still yield an empty patch for untracked files.
    // Skip for binary files — there is no useful text content to show as additions.
    if (result.isEmpty() && !isBinary) {
        uint32_t mode = 0;
        if (!getIndexBlob(activeRepo(), filePath, &mode)) {
            std::vector<QString> lines = readWorkdirLines(activeRepo(), filePath);
            if (!lines.empty() && lines.back().isEmpty())
                lines.pop_back();
            for (size_t i = 0; i < lines.size(); ++i)
                result.append(GitDiff(GitDiff::Added, -1, static_cast<int>(i) + 1, lines[i]));
        }
    }

    emitGitCommand(QString("git diff %1 -- %2")
                       .arg(quoteCommandArg(headCommitHash),
                            quoteCommandArg(filePath)));

    return GitResult(true, QVariant::fromValue(result),
                     isBinary ? kBinaryDiffMessage
                              : QStringLiteral("Working directory diff retrieved successfully."));
}

GitResult GitStatus::getCommitFileChanges(const QString &commitHash)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "repository not open.");

    if (commitHash.isEmpty())
        return GitResult(false, QVariant(), "Invalid commit hash.");

    // Retrieve commit object for the specified commit hash
    git_commit *commit = nullptr;
    git_object *commitObj = nullptr;
    int result = git_revparse_single(&commitObj,  activeRepo(), commitHash.toUtf8().constData());
    if (result != GIT_OK || !commitObj) {
        return GitResult(false, QVariant(), "Failed to retrieve commit.");
    }
    commit = reinterpret_cast<git_commit*>(commitObj);

    // Retrieve the commit tree (snapshot of the file system for this commit)
    git_tree *commitTree = nullptr;
    result = git_commit_tree(&commitTree, commit);
    if (result != GIT_OK || !commitTree) {
        git_object_free(commitObj);
        return GitResult(false, QVariant(), "Failed to retrieve commit tree.");
    }

    // Retrieve the parent tree if the commit has parents (i.e., it's not the initial commit)
    git_tree *parentTree = nullptr;
    if (git_commit_parentcount(commit) > 0) {
        git_commit *parent = nullptr;
        result = git_commit_parent(&parent, commit, 0);  // Get the first parent
        if (result != GIT_OK || !parent) {
            git_tree_free(commitTree);
            git_object_free(commitObj);
            return GitResult(false, QVariant(), "Failed to retrieve parent commit.");
        }
        result = git_commit_tree(&parentTree, parent);
        git_commit_free(parent);
        if (result != GIT_OK || !parentTree) {
            git_tree_free(commitTree);
            git_object_free(commitObj);
            return GitResult(false, QVariant(), "Failed to retrieve parent tree.");
        }
    }

    // Retrieve the diff between the commit and its parent
    git_diff *diff = nullptr;
    GitResult diffResult = getDiffBetweenTrees(parentTree, commitTree, diff);
    if (!diffResult.success()) {
        git_tree_free(commitTree);
        git_tree_free(parentTree);
        git_object_free(commitObj);
        return GitResult(false, QVariant(), diffResult.errorMessage());
    }

    // Process the diff result and return the file changes
    QList<GitFileStatus> fileChanges = processDiff(diff);
    git_diff_free(diff);
    git_tree_free(commitTree);
    git_tree_free(parentTree);
    git_object_free(commitObj);

    emitGitCommand(QString("git show --name-status --stat %1").arg(quoteCommandArg(commitHash)));

    return GitResult(true, QVariant::fromValue(fileChanges), "File changes retrieved successfully.");
}

GitResult GitStatus::getDiffView(const QString &filePath, bool staged)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    if (staged) {
        // compare HEAD to index
        return getStagedDiffView(filePath);
    } else {
        // compare index to workdir
        return getUnstagedDiffView(filePath);
    }
}

GitResult GitStatus::saveFile(const QString& filePath, const QStringList& rows)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    const char* workdir = git_repository_workdir(activeRepo());
    if (!workdir)
        return GitResult(false, QVariant(), "No working directory");

    QString repoPath = QString::fromUtf8(workdir);
    QString fullPath = QDir(repoPath).filePath(filePath);

    QFile file(fullPath);

    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        return GitResult(false, QVariant(), file.errorString());
    }

    QTextStream out(&file);

    for (const QString &line : rows) {
        out << line << "\n";
    }

    file.close();
    return GitResult(true, QVariant(), "File saved successfully");
}

GitResult GitStatus::getUnstagedDiffView(const QString &filePath)
{
    // diff lines (existing)
    GitResult diffRes = getDiff(filePath);
    if (!diffRes.success())
        return diffRes;

    const bool isBinary = diffRes.errorMessage() == kBinaryDiffMessage;

    QVariantMap out;
    out["oldText"] = QString();
    out["newText"] = QString();
    out["lines"] = diffRes.data();
    out["isBinary"] = isBinary;

    // A binary file has no text to compare or edit.
    if (isBinary)
        return GitResult(true, out);

    // old/index text
    uint32_t mode = 0;
    auto indexBlob = getIndexBlob(activeRepo(), filePath, &mode);
    if (indexBlob)
        out["oldText"] = joinLines(readBlobLines(indexBlob.get()));

    // new/workdir text
    out["newText"] = joinLines(readWorkdirLines(activeRepo(), filePath));

    return GitResult(true, out);
}

bool GitStatus::hasConflictMarkers(const QString &filePath)
{
    if (!m_currentRepo || !activeRepo())
        return false;

    enum { Outside, InOurs, InTheirs } state = Outside;
    
    for (const QString& line : readWorkdirLines(activeRepo(), filePath)) {
        if (line.startsWith("<<<<<<<"))
            state = InOurs;
        else if (line.startsWith("=======") && state == InOurs)
            state = InTheirs;
        else if (line.startsWith(">>>>>>>") && state == InTheirs)
            return true;
    }

    return false;
}

bool GitStatus::isUnmerged(const QString &filePath) const
{
    git_index* indexRaw = nullptr;
    if (!activeRepo() || git_repository_index(&indexRaw, activeRepo()) != GIT_OK)
        return false;

    UniqueIndex index(indexRaw);

    const git_index_entry* ancestor = nullptr;
    const git_index_entry* ours     = nullptr;
    const git_index_entry* theirs   = nullptr;
    const QByteArray path = filePath.toUtf8();

    return git_index_conflict_get(&ancestor, &ours, &theirs, index.get(), path.constData()) == GIT_OK;
}

QStringList GitStatus::unmergedPaths() const
{
    QStringList paths;

    git_index* indexRaw = nullptr;
    if (!activeRepo() || git_repository_index(&indexRaw, activeRepo()) != GIT_OK)
        return paths;

    UniqueIndex index(indexRaw);

    git_index_conflict_iterator* iterator = nullptr;
    if (git_index_conflict_iterator_new(&iterator, index.get()) != GIT_OK)
        return paths;

    const git_index_entry* ancestor = nullptr;
    const git_index_entry* ours     = nullptr;
    const git_index_entry* theirs   = nullptr;
    while (git_index_conflict_next(&ancestor, &ours, &theirs, iterator) == GIT_OK) {
        const git_index_entry* entry = ours ? ours : (theirs ? theirs : ancestor);
        if (entry && entry->path)
            paths.append(QString::fromUtf8(entry->path));
    }

    git_index_conflict_iterator_free(iterator);
    return paths;
}

GitResult GitStatus::resetIndexToHead(const QStringList &paths)
{
    if (paths.isEmpty())
        return GitResult(true);

    auto failure = [](const QString& what) {
        const git_error* e = git_error_last();
        return GitResult(false, QVariant(),
                         QString("Failed to reset the index to HEAD: %1%2")
                             .arg(what, e ? QString(" (%1)").arg(e->message) : QString()));
    };

    git_object* headTreeObject = nullptr;
    if (git_revparse_single(&headTreeObject, activeRepo(), "HEAD^{tree}") != GIT_OK)
        return failure("HEAD has no tree");

    git_tree* headTree = reinterpret_cast<git_tree*>(headTreeObject);

    git_index* indexRaw = nullptr;
    if (git_repository_index(&indexRaw, activeRepo()) != GIT_OK) {
        git_object_free(headTreeObject);
        return failure("cannot open the index");
    }
    UniqueIndex index(indexRaw);

    for (const QString& path : paths) {
        const QByteArray pathUtf8 = path.toUtf8();

        int error = git_index_conflict_remove(index.get(), pathUtf8.constData());
        if (error == GIT_ENOTFOUND)
            error = GIT_OK;

        if (error == GIT_OK) {
            git_tree_entry* headEntry = nullptr;
            if (git_tree_entry_bypath(&headEntry, headTree, pathUtf8.constData()) == GIT_OK) {
                git_index_entry entry = {};
                entry.mode = git_tree_entry_filemode(headEntry);
                entry.path = pathUtf8.constData();
                git_oid_cpy(&entry.id, git_tree_entry_id(headEntry));

                error = git_index_add(index.get(), &entry);
                git_tree_entry_free(headEntry);
            } else {
                error = git_index_remove(index.get(), pathUtf8.constData(), 0);
                if (error == GIT_ENOTFOUND)
                    error = GIT_OK;
            }
        }

        if (error != GIT_OK) {
            git_object_free(headTreeObject);
            git_index_read(index.get(), true);   // drop the partial changes
            return failure(QString("'%1'").arg(path));
        }
    }

    git_object_free(headTreeObject);

    if (git_index_write(index.get()) != GIT_OK) {
        git_index_read(index.get(), true);
        return failure("cannot write the index");
    }

    return GitResult(true);
}

GitResult GitStatus::getStagedDiffView(const QString &filePath)
{
    // diff lines (HEAD to index)
    GitResult diffRes = getStagedDiff(filePath);
    if (!diffRes.success())
        return diffRes;

    // A binary file has no text to compare, so skip reading its blobs as lines.
    if (diffRes.errorMessage() == kBinaryDiffMessage) {
        QVariantMap out;
        out["oldText"] = QString();
        out["newText"] = QString();
        out["lines"] = diffRes.data();
        out["isBinary"] = true;
        return GitResult(true, out);
    }

    // old/head text
    QString oldText;
    git_object *headObj = nullptr;
    git_tree *headTree = nullptr;


    int error = git_revparse_single(&headObj, activeRepo(), "HEAD");
    if (error == GIT_OK && headObj) {
        // Got HEAD Commit

        git_commit *headCommit = reinterpret_cast<git_commit*>(headObj);
        error = git_commit_tree(&headTree, headCommit);
        if (error == GIT_OK && headTree) {
            // Loaded the tree snapshot from HEAD

            QByteArray pathBytes = filePath.toUtf8();
            const char* path = pathBytes.constData();
            git_tree_entry *entry = nullptr;
            error = git_tree_entry_bypath(&entry, headTree, path);
            if (error == GIT_OK && entry) {
                // Found the filePath in commit snapshot

                git_object *blobObj = nullptr;
                error = git_tree_entry_to_object(&blobObj, activeRepo(), entry);
                if (error == GIT_OK && blobObj && git_object_type(blobObj) == GIT_OBJECT_BLOB) {
                    // Ensured it is a file (blob)

                    git_blob *blob = reinterpret_cast<git_blob*>(blobObj);
                    oldText = joinLines(readBlobLines(blob));
                    git_blob_free(blob);
                }
                git_tree_entry_free(entry);
            }
        }
    }

    // Clean up HEAD objects
    if (headTree) git_tree_free(headTree);
    if (headObj) git_object_free(headObj);

    // new/index text
    uint32_t mode = 0;
    auto indexBlob = getIndexBlob(activeRepo(), filePath, &mode);
    QString newText;
    if (indexBlob) {
        newText = joinLines(readBlobLines(indexBlob.get()));
    } else {
        newText = "";
    }

    QVariantMap out;
    out["oldText"] = oldText;
    out["newText"] = newText;
    out["lines"] = diffRes.data();
    out["isBinary"] = false;

    return GitResult(true, out);
}

GitResult GitStatus::getStagedDiff(const QString &filePath)
{
    QList<GitDiff> result;

    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available. Please open a repository first.");

    git_object *headObj = nullptr;
    git_tree *headTree = nullptr;
    git_diff *diff = nullptr;

    // Get HEAD commit and tree
    int error = git_revparse_single(&headObj, activeRepo(), "HEAD");
    if (error != GIT_OK) {
        return GitResult(false, QVariant(), "Failed to get HEAD commit");
    }

    git_commit *headCommit = reinterpret_cast<git_commit*>(headObj);
    error = git_commit_tree(&headTree, headCommit);
    if (error != GIT_OK) {
        git_object_free(headObj);
        return GitResult(false, QVariant(), "Failed to get HEAD tree");
    }

    // Create diff between HEAD tree and index
    git_diff_options opts = GIT_DIFF_OPTIONS_INIT;
    opts.flags |= GIT_DIFF_PATIENCE | GIT_DIFF_INDENT_HEURISTIC | GIT_DIFF_MINIMAL;

    // Set pathspec to only include the specific file
    QByteArray pathBytes = filePath.toUtf8();
    char* path = const_cast<char*>(pathBytes.constData());
    opts.pathspec.strings = &path;
    opts.pathspec.count = 1;

    // every single line of the file that isn't changed as a 'Context' line.
    opts.context_lines = 100000;
    opts.interhunk_lines = 100000;

    error = git_diff_tree_to_index(&diff, activeRepo(), headTree, nullptr, &opts);
    if (error != GIT_OK) {
        git_tree_free(headTree);
        git_object_free(headObj);
        return GitResult(false, QVariant(), "Failed to create diff between HEAD and index");
    }

    // Process the diff lines
    struct RawLine { char origin; int old_no; int new_no; QString content; };
    std::vector<RawLine> rawLines;

    git_diff_print(diff, GIT_DIFF_FORMAT_PATCH, [](
                                                        const git_diff_delta*, const git_diff_hunk*, const git_diff_line *line, void *payload) -> int {
        auto *vec = static_cast<std::vector<RawLine>*>(payload);

        if (line->origin == GIT_DIFF_LINE_CONTEXT ||
            line->origin == GIT_DIFF_LINE_ADDITION ||
            line->origin == GIT_DIFF_LINE_DELETION) {

            QString content = QString::fromUtf8(line->content, line->content_len);
            content.remove('\n').remove('\r');
            vec->push_back({line->origin, line->old_lineno, line->new_lineno, content});
        }
        return 0;
    }, &rawLines);

    const bool isBinary = diffHasBinaryDelta(diff);

    // Convert raw lines to GitDiff objects
    for (size_t i = 0; i < rawLines.size(); ++i) {
        if (rawLines[i].origin == GIT_DIFF_LINE_DELETION &&
            (i + 1) < rawLines.size() &&
            rawLines[i+1].origin == GIT_DIFF_LINE_ADDITION) {

            result.append(GitDiff(GitDiff::Modified, rawLines[i].old_no, rawLines[i+1].new_no,
                                  rawLines[i].content, rawLines[i+1].content));
            i++;
        }
        else if (rawLines[i].origin == GIT_DIFF_LINE_DELETION) {
            result.append(GitDiff(GitDiff::Deleted, rawLines[i].old_no, -1, rawLines[i].content));
        }
        else if (rawLines[i].origin == GIT_DIFF_LINE_ADDITION) {
            result.append(GitDiff(GitDiff::Added, -1, rawLines[i].new_no, rawLines[i].content));
        }
        else {
            result.append(GitDiff(GitDiff::Context, rawLines[i].old_no, rawLines[i].new_no, rawLines[i].content));
        }
    }

    // Clean up
    if (diff) git_diff_free(diff);
    if (headTree) git_tree_free(headTree);
    if (headObj) git_object_free(headObj);

    emitGitCommand(QString("git diff --cached -- %1").arg(quoteCommandArg(filePath)));

    return GitResult(true, QVariant::fromValue(result), isBinary ? kBinaryDiffMessage : QString());
}

GitResult GitStatus::getChunkedDiffView(const QString &filePath, bool staged)
{
    GitResult diffRes = staged ? getStagedDiff(filePath) : getDiff(filePath);
    if (!diffRes.success())
        return diffRes;

    QList<GitDiff> diffList = diffRes.data().value<QList<GitDiff>>();

    QVariantList allLines;
    for (const GitDiff &d : diffList) {
        allLines.append(gitDiffToMap(d));
    }

    QVariantList chunks;

    int i = 0;
    const int N = allLines.size();

    while (i < N) {
        QVariantMap line = allLines[i].toMap();

        if (isContextLine(line)) {
            int ctxStart = i;
            while (i < N && isContextLine(allLines[i].toMap()))
                i++;

            int ctxEnd = i - 1;

            QVariantMap hidden;
            hidden["chunkType"]   = "hidden";
            hidden["hiddenCount"] = ctxEnd - ctxStart + 1;

            QVariantMap first   = allLines[ctxStart].toMap();
            hidden["oldStart"]  = first["oldLine"];
            hidden["newStart"]  = first["newLine"];

            QVariantList hiddenLines;
            for (int j = ctxStart; j <= ctxEnd; ++j)
                hiddenLines.append(allLines[j]);
            hidden["hiddenLines"] = hiddenLines;

            chunks.append(hidden);
        } else {
            int hunkStart = i;
            while (i < N && !isContextLine(allLines[i].toMap())) i++;
            int hunkEnd = i - 1;

            QVariantMap changed;
            changed["chunkType"] = "changed";
            changed["oldStart"]  = allLines[hunkStart].toMap()["oldLine"];
            changed["oldEnd"]    = allLines[hunkEnd].toMap()["oldLine"];
            changed["newStart"]  = allLines[hunkStart].toMap()["newLine"];
            changed["newEnd"]    = allLines[hunkEnd].toMap()["newLine"];

            QVariantList lines;
            for (int j = hunkStart; j <= hunkEnd; ++j)
                lines.append(allLines[j]);
            changed["lines"] = lines;

            chunks.append(changed);
        }
    }

    QVariantMap resultData;
    resultData["chunks"] = chunks;
    resultData["isBinary"] = diffRes.errorMessage() == kBinaryDiffMessage;
    return GitResult(true, resultData);
}

QVariantMap GitStatus::gitDiffToMap(const GitDiff &d)
{
    QVariantMap m;
    m["type"]       = static_cast<int>(d.type());
    m["oldLine"]    = d.oldLine();
    m["newLine"]    = d.newLine();
    m["content"]    = d.content();
    m["newContent"] = d.newContent();
    return m;
}

bool GitStatus::isContextLine(const QVariantMap &line) const
{
    return line.value("type").toInt() == static_cast<int>(GitDiff::Context);
}

GitResult GitStatus::stageSelectedLines(const QString &filePath, int startLine, int endLine, int mode)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    QString stagedText = buildSelectedLinesContent(filePath, startLine, endLine, mode);
    if (stagedText.isEmpty())
        return GitResult(false, QVariant(), "Failed to build selected lines.");

    uint32_t baseMode = 0;
    getIndexBlob(activeRepo(), filePath, &baseMode);

    // Convert the staged (LF) content to worktree representation (CRLF if needed)
    QByteArray smudged = smudgeText(activeRepo(), filePath, stagedText);

    const char* workdir = git_repository_workdir(activeRepo());
    QString absPath = QDir(QString::fromUtf8(workdir)).filePath(filePath);
    QFile wf(absPath);
    if (!wf.open(QIODevice::ReadOnly)) {
        return writeIndexFromBuffer(activeRepo(), filePath, stagedText.toUtf8(), baseMode);
    }
    QByteArray worktreeBytes = wf.readAll();
    wf.close();

    GitResult writeResult;
    if (smudged == worktreeBytes) {
        writeResult = addToIndex(filePath, false);  // Stage via real file
    } else {
        // Partial stage: still need to update the index with our reconstructed (LF) text
        writeResult = writeIndexFromBuffer(activeRepo(), filePath, stagedText.toUtf8(), baseMode);
    }

    if (writeResult.success()) {
        emitGitCommand(QString("git add -p -- %1").arg(quoteCommandArg(filePath)));
    }

    return writeResult;
}

QString GitStatus::buildSelectedLinesContent(const QString &filePath, int startLine, int endLine, int mode)
{
    const git_delta_t type = static_cast<git_delta_t>(mode);
    uint32_t baseMode = 0;
    auto indexBlob = getIndexBlob(activeRepo(), filePath, &baseMode);
    if (!indexBlob)
        return {};

    const auto indexLines = readBlobLines(indexBlob.get());

    git_diff *diffRaw = nullptr;
    git_diff_options diffOpts = GIT_DIFF_OPTIONS_INIT;
    diffOpts.flags |= (GIT_DIFF_PATIENCE | GIT_DIFF_MINIMAL);

    QByteArray pathUtf8 = filePath.toUtf8();
    char *path = const_cast<char *>(pathUtf8.constData());
    diffOpts.pathspec.strings = &path;
    diffOpts.pathspec.count = 1;
    git_diff_index_to_workdir(&diffRaw, activeRepo(), nullptr, &diffOpts);

    UniqueDiff diff(diffRaw);
    git_patch *patchRaw = nullptr;
    if (git_patch_from_diff(&patchRaw, diff.get(), 0) != GIT_OK)
        return {};

    UniquePatch patch(patchRaw);
    const auto selectedLines = applySelectedFromPatch(indexLines, patch.get(), startLine, endLine);
    QString selectedText = joinLines(selectedLines);

    const char *rawContent = static_cast<const char *>(git_blob_rawcontent(indexBlob.get()));
    git_object_size_t rawSize = git_blob_rawsize(indexBlob.get());
    QByteArray originalData = QByteArray::fromRawData(rawContent, static_cast<int>(rawSize));

    git_filter_list *filters = nullptr;
    if (git_filter_list_load(&filters, activeRepo(), nullptr,
                             filePath.toUtf8().constData(),
                             GIT_FILTER_TO_ODB, GIT_FILTER_DEFAULT) == 0) {
        git_buf src = GIT_BUF_INIT;
        git_buf filtered = GIT_BUF_INIT;

        QByteArray utf8 = selectedText.toUtf8();
        git_buf_set(&src, utf8.constData(), utf8.size());

        if (git_filter_list_apply_to_data(&filtered, filters, &src) == 0) {
            selectedText = QString::fromUtf8(filtered.ptr, filtered.size);
        }

        git_buf_dispose(&src);
        git_buf_dispose(&filtered);
        git_filter_list_free(filters);
    }

    return selectedText;
}

GitResult GitStatus::writeIndexFromBuffer(git_repository* repo,
                                          const QString& filePath,
                                          const QByteArray& contentUtf8,
                                          uint32_t modeIfKnown)
{
    git_index* idxRaw = nullptr;
    if (git_repository_index(&idxRaw, repo) != GIT_OK)
        return GitResult(false, QVariant(), "Failed to open index");

    UniqueIndex idx(idxRaw);

    git_index_entry entry;
    std::memset(&entry, 0, sizeof(entry));

    QByteArray p = filePath.toUtf8();
    entry.path = p.constData();

    // Use existing mode if available; default to 0100644 for a normal file.
    entry.mode = (modeIfKnown != 0) ? modeIfKnown : 0100644;

    const int rc = git_index_add_frombuffer(idx.get(), &entry,
                                            contentUtf8.constData(),
                                            (size_t)contentUtf8.size());
    if (rc != GIT_OK)
        return GitResult(false, QVariant(), "git_index_add_frombuffer failed");

    if (git_index_write(idx.get()) != GIT_OK)
        return GitResult(false, QVariant(), "Failed to write index");

    return GitResult(true, QVariant(), "Selected lines staged into index");
}

std::vector<QString> GitStatus::readWorkdirLines(git_repository* repo, const QString& filePath)
{
    const char* wd = git_repository_workdir(repo);
    if (!wd) return {};

    const QString absPath = QDir(QString::fromUtf8(wd)).filePath(filePath);
    QFile f(absPath);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};

    QTextStream in(&f);
    QString raw = in.readAll();
    return splitLines(raw);
}

std::vector<QString> GitStatus::applySelectedFromPatch(const std::vector<QString> &indexLines,
                                                       git_patch *patch,
                                                       int startLine,
                                                       int endLine)
{
    std::vector<QString> out;
    out.reserve(indexLines.size() + 64);

    size_t hunkCount = git_patch_num_hunks(patch);
    int basePos = 1; // Current line in the Index (old file)

    for (size_t h = 0; h < hunkCount; ++h) {
        const git_diff_hunk* hunk = nullptr;
        size_t linesInHunk = 0;
        if (git_patch_get_hunk(&hunk, &linesInHunk, patch, h) != GIT_OK) continue;

        // Copy context lines from Index that appear before this hunk
        while (basePos < (int)hunk->old_start && basePos <= (int)indexLines.size()) {
            out.push_back(indexLines[basePos - 1]);
            basePos++;
        }

        bool lastLineWasStagedDeletion = false;

        for (size_t li = 0; li < linesInHunk; ++li) {
            const git_diff_line* line = nullptr;
            git_patch_get_line_in_hunk(&line, patch, h, li);
            char origin = (char)line->origin;

            if (origin == GIT_DIFF_LINE_CONTEXT) {
                if (basePos <= (int)indexLines.size()) {
                    out.push_back(indexLines[basePos - 1]);
                }
                basePos++;
                lastLineWasStagedDeletion = false; // Reset tracking
            }
            else if (origin == GIT_DIFF_LINE_DELETION) {
                // Check if the user selected this line (using Old Line Number)
                bool stageDelete = (line->old_lineno >= startLine && line->old_lineno <= endLine);

                if (stageDelete) {
                    // Stage the deletion: skip the index line (remove it)
                    basePos++;
                    lastLineWasStagedDeletion = true;
                } else {
                    // Don't stage: Keep the original index line
                    if (basePos <= (int)indexLines.size()) {
                        out.push_back(indexLines[basePos - 1]);
                    }
                    basePos++;
                    lastLineWasStagedDeletion = false;
                }
            }
            else if (origin == GIT_DIFF_LINE_ADDITION) {
                bool isWithinRange = (line->new_lineno >= startLine && line->new_lineno <= endLine) ||
                                     (line->old_lineno >= startLine && line->old_lineno <= endLine && line->old_lineno != 0);

                bool stageAdd = isWithinRange || lastLineWasStagedDeletion;

                if (stageAdd) {
                    QString add = QString::fromUtf8(line->content, (int)line->content_len);
                    add.remove('\n').remove('\r');
                    out.push_back(add);
                }
            }
        }
    }

    // Copy remaining lines after all hunks
    while (basePos <= (int)indexLines.size()) {
        out.push_back(indexLines[basePos - 1]);
        basePos++;
    }

    return out;
}

std::vector<QString> GitStatus::readBlobLines(git_blob *blob)
{
    if (!blob) return {};
    const char* content = static_cast<const char*>(git_blob_rawcontent(blob));
    const size_t size   = git_blob_rawsize(blob);
    const QString raw   = QString::fromUtf8(content, (int)size);
    return splitLines(raw);
}

std::vector<QString> GitStatus::splitLines(const QString& raw)
{
    QString s = raw;
    s.replace("\r\n", "\n").replace('\r', '\n');
    const QStringList ql = s.split('\n', Qt::KeepEmptyParts);

    std::vector<QString> out;
    out.reserve(ql.size());
    for (const auto& x : ql) out.push_back(x);
    return out;
}

QString GitStatus::joinLines(const std::vector<QString>& lines)
{
    QString out;
    out.reserve(4096);
    for (int i = 0; i < (int)lines.size(); ++i) {
        out += lines[(size_t)i];
        if (i + 1 < (int)lines.size()) out += '\n';
    }
    return out;
}

UniqueBlob GitStatus::getIndexBlob(git_repository* repo, const QString& filePath, uint32_t* outMode)
{
    git_index* idxRaw = nullptr;
    if (git_repository_index(&idxRaw, repo) != GIT_OK)
        return UniqueBlob(nullptr);

    UniqueIndex idx(idxRaw);

    QByteArray p = filePath.toUtf8();
    const git_index_entry* ent = git_index_get_bypath(idx.get(), p.constData(), 0);
    if (!ent) return UniqueBlob(nullptr);

    if (outMode) *outMode = ent->mode;

    git_blob* blob = nullptr;
    if (git_blob_lookup(&blob, repo, &ent->id) != GIT_OK)
        return UniqueBlob(nullptr);

    return UniqueBlob(blob);
}

GitResult GitStatus::getDiffBetweenTrees(git_tree* oldTree, git_tree* newTree, git_diff*& diff)
{
    git_diff_options opts = GIT_DIFF_OPTIONS_INIT;
    opts.flags |= GIT_DIFF_PATIENCE | GIT_DIFF_INDENT_HEURISTIC | GIT_DIFF_MINIMAL;

    int result = git_diff_tree_to_tree(&diff, activeRepo(), oldTree, newTree, &opts);
    if (result != GIT_OK || !diff) {
        return GitResult(false, QVariant(), "Failed to create diff between trees.");
    }
    return GitResult(true, QVariant(), "Diff created successfully.");
}

QList<GitFileStatus> GitStatus::processDiff(git_diff* diff)
{
    QList<GitFileStatus> fileList;

    size_t numDeltas = git_diff_num_deltas(diff);
    for (size_t i = 0; i < numDeltas; ++i) {
        const git_diff_delta *delta = git_diff_get_delta(diff, i);

        // Get the file patch for each delta
        git_patch *patch = nullptr;
        size_t additions = 0, deletions = 0;
        int result = git_patch_from_diff(&patch, diff, i);
        if (result == GIT_OK && patch) {
            git_patch_line_stats(nullptr, &additions, &deletions, patch);
            git_patch_free(patch);
        }

        int addCount = static_cast<int>(additions);
        int delCount = static_cast<int>(deletions);

        GitFileStatus fileInfo = GitFileStatus(delta, addCount, delCount);

        fileList.append(fileInfo);
    }

    return fileList;
}

GitResult GitStatus::revertFile(const QString &filePath)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    // Configure checkout options
    git_checkout_options opts = GIT_CHECKOUT_OPTIONS_INIT;

    // GIT_CHECKOUT_FORCE ensures we overwrite local workdir changes.
    // GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH prevents accidental glob expansion.
    // GIT_CHECKOUT_REMOVE_UNTRACKED removes untracked files not in index
    opts.checkout_strategy = GIT_CHECKOUT_FORCE | GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH | GIT_CHECKOUT_REMOVE_UNTRACKED;

    // Convert QString path to the format required by git_strarray
    QByteArray pathUtf8 = filePath.toUtf8();
    char* path = pathUtf8.data();
    opts.paths.strings = &path;
    opts.paths.count = 1;

    const bool unmerged = isUnmerged(filePath);
    if (unmerged) {
        GitResult resetResult = resetIndexToHead({ filePath });
        if (!resetResult.success())
            return GitResult(false, QVariant(), "Failed to revert file: " + resetResult.errorMessage());
    }

    // Perform checkout from the index to the working directory
    int error = git_checkout_index(activeRepo(), nullptr, &opts);

    if (error != GIT_OK) {
        const git_error *e = git_error_last();
        QString errorMsg = e ? QString::fromUtf8(e->message) : "Unknown error during checkout";
        return GitResult(false, QVariant(), "Failed to revert file: " + errorMsg);
    }

    emitGitCommand(QString(unmerged ? "git restore --source=HEAD --staged --worktree -- %1"
                                    : "git checkout -- %1").arg(quoteCommandArg(filePath)));

    return GitResult(true, filePath, "File reverted successfully to index state.");
}

GitResult GitStatus::revertSelectedLines(const QString &filePath, int startLine, int endLine, int mode)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    // Get the "Source of Truth" (The Index/Staged version)
    uint32_t baseMode = 0;
    auto indexBlob = getIndexBlob(activeRepo(), filePath, &baseMode);
    if (!indexBlob)
        return GitResult(false, QVariant(), "File not found in index.");

    const auto indexLines = readBlobLines(indexBlob.get());

    // Generate the patch (Index -> Workdir)
    git_diff* diffRaw = nullptr;
    git_diff_options diffOpts = GIT_DIFF_OPTIONS_INIT;
    QByteArray pathUtf8 = filePath.toUtf8();
    char* path = pathUtf8.data();
    diffOpts.pathspec.strings = &path;
    diffOpts.pathspec.count = 1;
    diffOpts.flags |= (GIT_DIFF_PATIENCE | GIT_DIFF_MINIMAL);

    git_diff_index_to_workdir(&diffRaw, activeRepo(), nullptr, &diffOpts);
    UniqueDiff diff(diffRaw);

    git_patch* patchRaw = nullptr;
    if (git_patch_from_diff(&patchRaw, diff.get(), 0) != GIT_OK)
        return GitResult(false, QVariant(), "No changes to revert.");
    UniquePatch patch(patchRaw);


    std::vector<QString> out;
    int basePos = 1; // Index line pointer
    bool lastLineWasReverted = false;
    size_t hunkCount = git_patch_num_hunks(patch.get());

    for (size_t h = 0; h < hunkCount; ++h) {
        const git_diff_hunk* hunk = nullptr;
        size_t linesInHunk = 0;
        git_patch_get_hunk(&hunk, &linesInHunk, patch.get(), h);

        // Copy context/unaffected lines before the hunk
        while (basePos < (int)hunk->old_start && basePos <= (int)indexLines.size()) {
            out.push_back(indexLines[basePos - 1]);
            basePos++;
        }

        for (size_t li = 0; li < linesInHunk; ++li) {
            const git_diff_line* line = nullptr;
            git_patch_get_line_in_hunk(&line, patch.get(), h, li);
            char origin = (char)line->origin;

            if (origin == GIT_DIFF_LINE_CONTEXT) {
                if (basePos <= (int)indexLines.size()) out.push_back(indexLines[basePos - 1]);
                basePos++;
                lastLineWasReverted = false;
            }
            else if (origin == GIT_DIFF_LINE_DELETION) {
                // To revert a deletion, we MUST keep the line from the index
                bool isSelected = (line->old_lineno >= startLine && line->old_lineno <= endLine);

                if (isSelected) {
                    // REVERT: Keep the index line (don't "delete" it)
                    if (basePos <= (int)indexLines.size()) out.push_back(indexLines[basePos - 1]);
                    basePos++;
                    lastLineWasReverted = true;
                } else {
                    // DISCARD REVERT: Follow the workdir (skip the line)
                    basePos++;
                    lastLineWasReverted = false;
                }
            }
            else if (origin == GIT_DIFF_LINE_ADDITION) {
                // To revert an addition, we OMIT the line from the workdir
                bool isSelected = (line->new_lineno >= startLine && line->new_lineno <= endLine) || lastLineWasReverted;

                if (isSelected) {
                    // REVERT: Do nothing (don't add the workdir line)
                } else {
                    // DISCARD REVERT: Keep the addition from the workdir
                    QString content = QString::fromUtf8(line->content, (int)line->content_len);
                    content.remove('\n').remove('\r');
                    out.push_back(content);
                }
            }
        }
    }

    // Copy remaining lines
    while (basePos <= (int)indexLines.size()) {
        out.push_back(indexLines[basePos - 1]);
        basePos++;
    }

    // WRITE TO DISK (Physical File)
    const char* wd = git_repository_workdir(activeRepo());
    QString absPath = QDir(QString::fromUtf8(wd)).filePath(filePath);
    QFile f(absPath);
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text)) {
        f.write(joinLines(out).toUtf8());
        f.close();
        emitGitCommand(QString("git checkout -p -- %1").arg(quoteCommandArg(filePath)));
        return GitResult(true, filePath, "Selected lines reverted.");
    }

    return GitResult(false, QVariant(), "Failed to write file to disk.");
}

GitResult GitStatus::revertAll()
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "No repository available.");

    const QStringList unmerged = unmergedPaths();
    GitResult resetResult = resetIndexToHead(unmerged);
    if (!resetResult.success())
        return GitResult(false, QVariant(), "Failed to revert all changes: " + resetResult.errorMessage());

    git_checkout_options opts = GIT_CHECKOUT_OPTIONS_INIT;

    // FORCE: Overwrite all local changes
    // RECREATE_MISSING: Restore files that were deleted in workdir
    // GIT_CHECKOUT_REMOVE_UNTRACKED removes untracked files not in index
    // The index is left free to update: that only refreshes its cached file stats, and without it
    // a file whose line endings changed on checkout (core.autocrlf) still reads as modified.
    opts.checkout_strategy = GIT_CHECKOUT_FORCE |
                             GIT_CHECKOUT_RECREATE_MISSING |
                             GIT_CHECKOUT_REMOVE_UNTRACKED;

    // Restore the working tree from the index rather than HEAD: only unstaged changes are
    // discarded, and staged files keep their content on disk.
    int error = git_checkout_index(activeRepo(), nullptr, &opts);

    if (error != GIT_OK) {
        const git_error *e = git_error_last();
        return GitResult(false, QVariant(),
                         QString("Failed to revert all changes: %1").arg(e ? e->message : "Unknown error"));
    }

    QString command = "git checkout -- . && git clean -fd";
    if (!unmerged.isEmpty()) {
        QStringList quoted;
        for (const QString& path : unmerged)
            quoted.append(quoteCommandArg(path));
        command.prepend(QString("git restore --source=HEAD --staged --worktree -- %1 && ").arg(quoted.join(' ')));
    }
    emitGitCommand(command);

    return GitResult(true, QVariant(), "All changes discarded.");
}

QByteArray GitStatus::smudgeText(git_repository* repo, const QString& path, const QString& lfContent)
{
    git_filter_list *filters = nullptr;
    if (git_filter_list_load(&filters, repo, nullptr,
                             path.toUtf8().constData(),
                             GIT_FILTER_TO_WORKTREE, GIT_FILTER_DEFAULT) != 0)
        return lfContent.toUtf8();

    git_buf src = GIT_BUF_INIT;
    git_buf dest = GIT_BUF_INIT;
    QByteArray utf8 = lfContent.toUtf8();
    git_buf_set(&src, utf8.constData(), utf8.size());

    int rc = git_filter_list_apply_to_data(&dest, filters, &src);
    git_filter_list_free(filters);
    git_buf_dispose(&src);

    if (rc == 0) {
        QByteArray result = QByteArray(dest.ptr, dest.size);
        git_buf_dispose(&dest);
        return result;
    }
    git_buf_dispose(&dest);
    return lfContent.toUtf8();
}

