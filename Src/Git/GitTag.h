#pragma once

#include <QObject>
#include <QQmlEngine>
#include <git2.h>
#include <QVariantList>

#include "GitResult.h"
#include "IGitController.h"

/**
 * @class GitTag
 * @brief Manages Git tagging operations, providing integration for both
 * the Utility Page and the Graph View.
 */
class GitTag : public IGitController
{
    Q_OBJECT
    QML_ELEMENT

public:
    explicit GitTag(QObject *parent = nullptr);

    /**
     * @brief Retrieves all tags in the current repository.
     * @return GitResult with data as QVariantList containing Maps of {name, commitId, message, isAnnotated}
     */
    Q_INVOKABLE GitResult list();

    /**
     * @brief Creates a new tag at a specific commit.
     * @param name The tag name (e.g., "v1.0.0")
     * @param targetId The full 40-character OID of the commit to tag
     * @param message If not empty, creates an 'Annotated' tag; otherwise 'Lightweight'
     * @param force If true, overwrites any existing tag with the same name
     * @return GitResult indicating success or failure
     */
    Q_INVOKABLE GitResult create(const QString &name,
                                 const QString &targetId,
                                 const QString &message = "",
                                 bool force = false);

    /**
     * @brief Deletes a tag from the repository.
     * @param name The name of the tag to delete
     * @return GitResult indicating success or failure
     */
    Q_INVOKABLE GitResult remove(const QString &name);

    /**
     * @brief Pushes a specific tag to a remote.
     * @param remote The remote to push to
     * @param name   The name of the tag to push
     * @param token  Personal access token, only used for HTTP(S) remotes
     * @return GitResult indicating success or failure
     */
    Q_INVOKABLE GitResult pushTag(const QString &remote, const QString &name, const QString &token);

    /**
    * @brief Deletes a specific tag from a remote.
    * @param remote The remote to delete the tag from
    * @param name   The name of the tag to delete from remote
    * @param token  Personal access token, only used for HTTP(S) remotes
    * @return GitResult indicating success or failure
    */
    Q_INVOKABLE GitResult pushDeleteTag(const QString &remote, const QString &name, const QString &token);

    /**
     * @brief Checks out the commit a tag points at, leaving HEAD detached (`git checkout <tag>`).
     *
     * Annotated tags are peeled to their commit. Uncommitted changes that don't touch the files
     * the checkout rewrites are carried over; if any would be overwritten, nothing changes.
     * @param tagName  The name of the tag to check out
     * @param commitId For a tag that is only on a remote: the commit it points at, checked out
     *                 as `git checkout --detach <commit>`. Ignored while the tag exists here.
     * @return GitResult indicating success or failure
     */
    Q_INVOKABLE GitResult checkout(const QString &tagName, const QString &commitId = QString());

    /**
     * @brief Lists the tags a remote has (`git ls-remote --tags <remote>`).
     *
     * Connects to the remote, so call it off the GUI thread. An annotated tag's peeled entry
     * ("v1^{}") gives the commit it points at.
     * @param remote The remote to ask
     * @param token  Personal access token, only used for HTTP(S) remotes
     * @return GitResult with data as a QVariantList of Maps {name, commitId}, sorted by name
     */
    Q_INVOKABLE GitResult remoteTags(const QString &remote, const QString &token = QString());

signals:
    /**
     * @brief Notifies the UI (Graph/Utility Card) that tags have changed.
     */
    void tagsChanged();

    /**
     * @brief Notifies the UI (Graph/Utility Card) that tag has been created.
     */
    void pushTagFinished(GitResult result);

    /**
     * @brief Notifies the UI (Graph/Utility Card) that tag has been deleted.
     */
    void pushDeleteTagFinished(GitResult result, QString tagName);

private:
    /**
     * @brief Internal payload for libgit2 foreach callback.
     */
    struct TagPayload {
        git_repository* repo;
        QVariantList* list;
    };

    /**
     * @brief Static callback required by libgit2 to iterate over tags.
     */
    static int tagForeachCallback(const char *name, git_oid *oid, void *payload);


    /**
     * @brief Uploads one refspec to a remote; shared by pushTag() and pushDeleteTag().
     * @param remote  The remote to upload to
     * @param refspec "refs/tags/<name>:refs/tags/<name>" to push, ":refs/tags/<name>" to delete
     * @param token   Personal access token, only used for HTTP(S) remotes
     * @return GitResult with the libgit2 error message on failure
     */
    GitResult uploadTagRefspec(const QString &remote, const QString &refspec, const QString &token);

    /**
     * @brief Writes \a commit's tree to the working directory for checkout(), keeping changes
     *        that don't collide.
     * @return GitResult with the reason on failure, naming \a tagName
     */
    GitResult checkoutTree(git_object *commit, const QString &tagName);

private:
    bool m_pushTagInProgress{false};
    bool m_pushDeleteTagInProgress{false};
};
