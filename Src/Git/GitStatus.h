#pragma once

#include <QObject>
#include <memory>
#include <vector>
#include <QString>

#include <git2/blob.h>
#include <git2/diff.h>
#include <git2/patch.h>
#include <git2/index.h>

#include "GitFileStatus.h"
#include "GitResult.h"
#include "IGitController.h"
#include "GitDiff.h"

// Smart pointer deleters for libgit2 types
struct IndexDeleter { void operator()(git_index* p) const { git_index_free(p); } };
struct BlobDeleter  { void operator()(git_blob* p)  const { git_blob_free(p);  } };
struct DiffDeleter  { void operator()(git_diff* p)  const { git_diff_free(p);  } };
struct PatchDeleter { void operator()(git_patch* p) const { git_patch_free(p); } };

using UniqueIndex = std::unique_ptr<git_index, IndexDeleter>;
using UniqueBlob  = std::unique_ptr<git_blob,  BlobDeleter>;
using UniqueDiff  = std::unique_ptr<git_diff,  DiffDeleter>;
using UniquePatch = std::unique_ptr<git_patch, PatchDeleter>;

class GitStatus : public IGitController
{
    Q_OBJECT
    QML_ELEMENT

public:
    explicit GitStatus(QObject *parent = nullptr);

    /**
     * \brief Stage a file for commit
     * \param filePath Path to the file to stage
     * \param isDeleted Flag indicating whether the file is deleted
     * \return GitResult with operation result
     */
    Q_INVOKABLE GitResult stageFile(const QString &filePath, bool isDeleted = false);

    /**
     * \brief Unstage a file
     * \param filePath Path to the file to unstage
     * \return GitResult with operation result
     */
    Q_INVOKABLE GitResult unstageFile(const QString &filePath);

    /**
     * \brief Stage all unstaged changes
     *
     * Reads the status once and updates the index in memory, so the index is written a single
     * time however many files change. Safe to call through callAsync().
     *
     * \param includeUntrackedFiles Include new files not yet tracked by git
     * \return GitResult with count of staged files
     */
    Q_INVOKABLE GitResult stageAll(bool includeUntrackedFiles = true);

    /**
     * \brief Unstage everything in the index, keeping the working tree as it is
     *
     * Equivalent of `git reset`. The index is written a single time. Safe to call through
     * callAsync().
     *
     * \return GitResult with count of unstaged files
     */
    Q_INVOKABLE GitResult unstageAll();

    /**
     * \brief Get list of currently staged files
     * \return GitResult with staged files list
     */
    Q_INVOKABLE GitResult getStagedFiles();

    /**
     * \brief Get repository status (staged/unstaged/untracked files)
     * \return GitResult with status information
     */
    Q_INVOKABLE GitResult status();

    /**
     * \brief Get repository status, optionally without per-file line counts.
     * \param withLineStats false leaves additionsCount and deletionsCount at 0, which skips a
     *        diff of every changed file and makes the call much faster on large change sets.
     */
    Q_INVOKABLE GitResult status(bool withLineStats);

    /**
     * \brief Stage or unstage a file in the repository index
     *
     * This method stages or unstages a file depending on the `isRemove` parameter. If `isRemove` is `false`,
     * the file will be staged. If `isRemove` is `true`, the file will be removed (unstaged).
     *
     * \param filePath The path to the file to stage or unstage
     * \param isRemove Flag indicating whether the file should be staged (false) or unstaged (true)
     * \return GitResult containing success status, file path, and operation message
     */
    GitResult addToIndex(const QString& filePath, bool isRemove = false);

    /**
     * Removes files or whole folders from the index and keeps them on disk.
     *
     * Equivalent of `git rm --cached -r -q --ignore-unmatch`. A path that is not in the index is
     * not an error, and the index is written once for the whole batch.
     *
     * @param paths Files or folders relative to the repository root
     * @return GitResult with data as the number of paths handled
     */
    Q_INVOKABLE GitResult removeFromIndex(const QStringList &paths);

    /**
    * @brief Retrieves a processed diff for a specific file.
    *
    * This function uses the Patience diff algorithm to compare the index with the
    * working directory and pairs deleted/added lines into a single row structure
    * for side-by-side visualization in QML.
    *
    * @param filePath The relative path of the file within the repository to diff.
    * @return A QVariantList of maps containing line data (type, oldLine, newLine, content, contentNew).
    */
    Q_INVOKABLE GitResult getDiff(const QString &filePath);

    /**
    * @brief Retrieves a side-by-side diff between two specific commits for a file.
    * @param oldCommitHash The hash of the base commit.
    * @param newCommitHash The hash of the target commit to compare against.
    * @param filePath The relative path of the file.
    */
    Q_INVOKABLE GitResult getDiff(const QString &oldCommitHash, const QString &newCommitHash,
                      const QString &filePath);

    /**
    * @brief Retrieves a side-by-side diff between HEAD and working directory for a file.
    * @param headCommitHash The hash of the HEAD commit.
    * @param filePath The relative path of the file.
    */
    Q_INVOKABLE GitResult getWorkingDirectoryDiff(const QString &headCommitHash,
                                                  const QString &filePath);

    /**
    * @brief Retrieves the list of files changed in a specific commit with their stats.
    *
    * This function compares the given commit with its parent (if any) and extracts
    * the list of modified, added, or deleted files along with line-level statistics
    * (additions and deletions counts).
    *
    * @param commitHash The SHA-1 hash of the commit to inspect.
    * @return A QVariantList of maps, where each map contains:
    * - "filePath" (QString): Relative path of the file.
    * - "status" (QString): "A" for Added, "D" for Deleted, "M" for Modified, "R" for Renamed.
    * - "additions" (int): Number of lines added in this file.
    * - "deletions" (int): Number of lines deleted in this file.
    */
    Q_INVOKABLE GitResult getCommitFileChanges(const QString &commitHash);

    /**
     * @brief Prepares a side-by-side diff view compatible with the QML DiffDelegate.
     * @param filePath Path to the file to inspect.
     * @param staged If true, show staged diff (HEAD to index); if false, show unstaged diff (index to workdir).
     */
    Q_INVOKABLE GitResult getDiffView(const QString& filePath, bool staged = false);

    /**
     * @brief Saves a file with the provided lines of text.
     * @param filePath Absolute or relative path to the file to save.
     * @param rows Lines of the file content after editing.
    */
    Q_INVOKABLE GitResult saveFile(const QString& filePath, const QStringList& rows);
    
    /**
     * @brief Surgically stages a specific range of lines from a file.
     * * This allows for "hunk staging" where only specific changes are moved to the index
     * while other changes in the same file remain in the working directory.
     * * @param filePath Relative path of the file.
     * @param startLine The first line number in the range.
     * @param endLine The last line number in the range.
     * @param mode The Git delta type (1: Added, 2: Deleted, 4: Modified).
     * @return GitResult indicating success or failure of the partial stage.
     */
    Q_INVOKABLE GitResult stageSelectedLines(const QString &filePath, int startLine, int endLine, int mode);

    /**
     * @brief Builds the file content for a partial line selection.
     *
     * Generates a new version of the file by applying only the selected line
     * changes from the working directory to the index version of the file.
     *
     * @param filePath Relative path of the file.
     * @param startLine The first line number in the selection.
     * @param endLine The last line number in the selection.
     * @param mode The Git delta type (1: Added, 2: Deleted, 4: Modified).
     * @return The generated file content, or an empty string if the content
     *         could not be constructed.
     */
    Q_INVOKABLE QString buildSelectedLinesContent(const QString &filePath, int startLine, int endLine, int mode);

    /**
     * @brief Discards all unstaged changes in a file, resetting it to the index state.
     * @param filePath Path to the file to revert.
     * @return GitResult indicating success or failure.
     */
    Q_INVOKABLE GitResult revertFile(const QString &filePath);

    /**
     * @brief Discards specific lines in the working directory.
     * @param filePath Path to the file.
     * @param startLine Selection start.
     * @param endLine Selection end.
     * @param mode The Git delta type.
     * @return GitResult indicating success.
     */
    Q_INVOKABLE GitResult revertSelectedLines(const QString &filePath, int startLine, int endLine, int mode);

    /**
     * @brief Discards all unstaged modifications in the repository.
     * * Restores the working directory from the index, so staged changes are kept, restores
     * deleted tracked files and removes untracked ones. Unmerged files are reset to HEAD,
     * which also ends their conflicts.
     * * @return GitResult indicating success.
     */
    Q_INVOKABLE GitResult revertAll();

    Q_INVOKABLE QString getHeadHash();

    /**
     * @brief Whether a tracked file has staged or unstaged changes; untracked files don't count.
     *
     * A quick check for asking before an action that rewrites the working directory.
     */
    Q_INVOKABLE bool hasUncommittedChanges();

    /// Returns a QVariantList of chunk objects ready for QML
    Q_INVOKABLE GitResult getChunkedDiffView(const QString &filePath, bool staged);

    /**
     * @brief Get unstaged diff view (index to workdir).
     * @param filePath Path to the file to inspect.
     */
    Q_INVOKABLE GitResult getUnstagedDiffView(const QString &filePath);

    /**
     * @brief Whether the working copy of a file still holds a complete conflict block
     *        (`<<<<<<<`, `=======`, `>>>>>>>`), i.e. staging it would record the markers.
     * @param filePath Path to the file to inspect.
     */
    Q_INVOKABLE bool hasConflictMarkers(const QString &filePath);

private:

    /**
     * @brief Whether the index holds conflict entries for a file instead of a single stage-0
     *        entry, e.g. after a conflicted merge or a quit rebase.
     * @param filePath Path to the file to inspect.
     */
    bool isUnmerged(const QString &filePath) const;

    /**
     * @brief Paths the index currently holds as conflicts rather than single entries.
     */
    QStringList unmergedPaths() const;

    /**
     * @brief Puts HEAD's version of each path back into the index, which also clears any
     *        conflict recorded for it. A path HEAD doesn't have is dropped from the index.
     * @param paths Paths to reset; nothing happens when empty.
     */
    GitResult resetIndexToHead(const QStringList &paths);

    /**
     * @brief Get staged diff view (HEAD to index).
     * @param filePath Path to the file to inspect.
     */
    GitResult getStagedDiffView(const QString &filePath);

    /**
     * @brief Get staged diff lines (HEAD to index).
     * @param filePath Path to the file to inspect.
     */
    GitResult getStagedDiff(const QString &filePath);

    /**
     * \brief Helper method to create a diff between two trees (commit snapshots).
     *
     * This method creates a diff between two trees (commit snapshots) for a given file.
     *
     * \param oldTree The old tree object (snapshot of the old commit)
     * \param newTree The new tree object (snapshot of the new commit)
     * \param diff The diff object that will contain the differences
     * \return GitResult containing success/failure status
     */
    GitResult getDiffBetweenTrees(git_tree *oldTree, git_tree *newTree, git_diff *&diff);
    /**
     * \brief Process a diff object and return a list of file changes.
     *
     * This method processes the diff and returns a list of file changes.
     *
     * \param diff The diff object to process
     * \return A list of file changes represented as GitDiff objects
     */
    QList<GitFileStatus> processDiff(git_diff *diff);

    /**
     * @brief Retrieves the blob from the current index for a specific file.
     * @param repo Pointer to the active repository.
     * @param filePath Path of the file.
     * @param outMode Pointer to store the file mode (permissions).
     * @return Unique pointer to the git_blob.
     */
    UniqueBlob getIndexBlob(git_repository *repo, const QString &filePath, uint32_t *outMode);

    /**
     * @brief Converts a git_blob into a list of strings (one per line).
     * @param blob The git blob to read.
     * @return A vector of line contents.
     */
    std::vector<QString> readBlobLines(git_blob *blob);

    /**
     * @brief Splits a raw string into a vector of lines, preserving empty lines.
     * @param raw The raw content string.
     * @return A vector of strings split by newline characters.
     */
    std::vector<QString> splitLines(const QString &raw);

    /**
     * @brief Joins a vector of lines back into a single newline-delimited string.
     * @param lines The lines to join.
     * @return A single formatted string.
     */
    QString joinLines(const std::vector<QString> &lines);

    /**
     * @brief Reads the actual file content currently on disk (Working Directory).
     * @param repo Pointer to the active repository.
     * @param filePath Path of the file.
     * @return A vector of lines from the physical file.
     */
    std::vector<QString> readWorkdirLines(git_repository *repo, const QString &filePath);

    /**
     * @brief Internal logic to merge a specific patch range into a set of base lines.
     * @param indexLines The current lines stored in the Git Index.
     * @param patch The diff patch containing the new changes.
     * @param startLine The selection start.
     * @param endLine The selection end.
     * @return The resulting lines after the selective application.
     */
    std::vector<QString> applySelectedFromPatch(const std::vector<QString>& indexLines,
                                                git_patch* patch,
                                                int startLine,
                                                int endLine);

    /**
    * @brief Directly updates the Git index with provided buffer content.
    * * Writes content to the object database and updates the index entry for filePath.
    * Used for partial staging where index content differs from the physical file.
    * * @param repo Active repository.
    * @param filePath Relative path of the file.
    * @param contentUtf8 New index content.
    * @param modeIfKnown File mode (e.g., 0100644). If 0, standard file mode is used.
    * @return GitResult success status.
    */
    GitResult writeIndexFromBuffer(git_repository *repo, const QString &filePath, const QByteArray &contentUtf8, uint32_t modeIfKnown);

    QVariantMap gitDiffToMap(const GitDiff &d);
    bool isContextLine(const QVariantMap &line) const;

    QByteArray smudgeText(git_repository* repo, const QString& path, const QString& lfContent);
};
