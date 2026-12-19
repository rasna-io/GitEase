#include "GitTag.h"
#include "GitCommandText.h"
#include "GitRemote.h"
#include "GitRepository.h"
#include "Auth/GitHttpsAuth.h"

#include <QMap>

#include <algorithm>

GitTag::GitTag(QObject *parent)
    : IGitController(parent)
{
}

GitResult GitTag::list()
{
    if (!m_currentRepo || !activeRepo()) {
        return GitResult(false, QVariant(), "Repository not open");
    }

    QVariantList tagList;
    TagPayload payload;
    payload.repo = activeRepo();
    payload.list = &tagList;

    int error = git_tag_foreach(activeRepo(), tagForeachCallback, &payload);

    if (error < 0) {
        return GitResult(false, QVariant(), "Failed to iterate tags");
    }

    // Sort the list alphabetically by tag name
    std::sort(tagList.begin(), tagList.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap()["name"].toString() < b.toMap()["name"].toString();
    });

    emitGitCommand("git tag -l");

    return GitResult(true, tagList);
}

GitResult GitTag::create(const QString &name, const QString &targetId, const QString &message, bool force)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "Repository not open");

    git_oid target_oid;
    git_object *target_obj = nullptr;
    git_signature *signature = nullptr;
    git_oid tag_oid;
    int error = 0;

    if (strcmp(targetId.toUtf8().constData(), "HEAD") == 0) {
        error = git_revparse_single(&target_obj, activeRepo(), "HEAD^{commit}");
        if (error != 0)
            return GitResult(false, "Failed to resolve HEAD");

        const git_oid *oid = git_object_id(target_obj);
        git_oid_cpy(&target_oid, oid);
    } else {
        if (git_oid_fromstr(&target_oid, targetId.toUtf8().constData()) < 0)
            return GitResult(false, QVariant(), "Invalid Commit ID");

        if (git_object_lookup(&target_obj, activeRepo(), &target_oid, GIT_OBJECT_ANY) < 0)
        {
            git_object_free(target_obj);
            return GitResult(false);
        }
    }

    if (message.isEmpty()) {
        error = git_tag_create_lightweight(&tag_oid, activeRepo(), name.toUtf8().constData(), target_obj, force ? 1 : 0);
    } else {
        QString identityReason;
        signature = defaultSignature(activeRepo(), &identityReason);
        if (!signature) {
            git_object_free(target_obj);
            return identityMissingResult(identityReason);
        }

        error = git_tag_create(&tag_oid, activeRepo(), name.toUtf8().constData(), target_obj, signature, message.toUtf8().constData(), force ? 1 : 0);
    }

    if (signature) git_signature_free(signature);
    if (target_obj) git_object_free(target_obj);

    if (error < 0)
        return GitResult(false);

    emitGitCommand(GitCommandText::createTag(name, message, force));

    emit tagsChanged();
    return GitResult(true);
}

GitResult GitTag::remove(const QString &name)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "Repository not open");

    int error = git_tag_delete(activeRepo(), name.toUtf8().constData());

    if (error < 0)
        return GitResult(false);

    emitGitCommand(GitCommandText::deleteTag(name));

    emit tagsChanged();
    return GitResult(true);
}

GitResult GitTag::pushTag(const QString &remote, const QString &name, const QString &token)
{
    GitResult result = uploadTagRefspec(remote, QString("refs/tags/%1:refs/tags/%1").arg(name), token);

    if (!result.success())
        return GitResult(false, QVariant(), "Push failed: " + result.errorMessage());

    emitGitCommand(GitCommandText::pushTag(remote, name));
    return GitResult(true, remote);
}

GitResult GitTag::pushDeleteTag(const QString &remote, const QString &name, const QString &token)
{
    GitResult result = uploadTagRefspec(remote, QString(":refs/tags/%1").arg(name), token);

    if (!result.success())
        return GitResult(false, QVariant(), "Remote delete failed: " + result.errorMessage());

    emitGitCommand(GitCommandText::pushDeleteTag(remote, name));
    return GitResult(true, remote);
}

GitResult GitTag::checkout(const QString &tagName, const QString &commitId)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "Repository not open");

    git_reference *tagRef = nullptr;
    const QByteArray refName = QString("refs/tags/%1").arg(tagName).toUtf8();
    if (git_reference_lookup(&tagRef, activeRepo(), refName.constData()) != GIT_OK) {
        if (commitId.isEmpty())
            return GitResult(false, QVariant(), QString("Tag '%1' not found.").arg(tagName));

        // Only on a remote: detach at the commit it points at, which a fetch brought here
        git_oid oid;
        git_object *commit = nullptr;
        if (git_oid_fromstr(&oid, commitId.toUtf8().constData()) != GIT_OK
            || git_object_lookup(&commit, activeRepo(), &oid, GIT_OBJECT_COMMIT) != GIT_OK)
            return GitResult(false, QVariant(),
                             QString("The commit of tag '%1' isn't in this repository yet. Fetch first.").arg(tagName));

        GitResult tree = checkoutTree(commit, tagName);
        git_object_free(commit);
        if (!tree.success())
            return tree;

        if (git_repository_set_head_detached(activeRepo(), &oid) != GIT_OK)
            return GitResult(false, QVariant(), QString("Failed to detach HEAD at tag '%1'.").arg(tagName));

        emitGitCommand(GitCommandText::checkoutCommit(commitId));
        return GitResult(true, QVariant(), QString("Checked out tag '%1'").arg(tagName));
    }

    git_object *targetCommit = nullptr;
    if (git_reference_peel(&targetCommit, tagRef, GIT_OBJECT_COMMIT) != GIT_OK) {
        git_reference_free(tagRef);
        return GitResult(false, QVariant(), QString("Tag '%1' does not point at a commit.").arg(tagName));
    }

    GitResult tree = checkoutTree(targetCommit, tagName);
    if (!tree.success()) {
        git_object_free(targetCommit);
        git_reference_free(tagRef);
        return tree;
    }

    // Detach HEAD through the tag's ref, so the reflog records "moving to <tag>" like git does
    git_annotated_commit *annotated = nullptr;
    int error = git_annotated_commit_from_ref(&annotated, activeRepo(), tagRef);
    if (error == GIT_OK)
        error = git_repository_set_head_detached_from_annotated(activeRepo(), annotated);

    git_annotated_commit_free(annotated);
    git_object_free(targetCommit);
    git_reference_free(tagRef);

    if (error != GIT_OK)
        return GitResult(false, QVariant(), QString("Failed to detach HEAD at tag '%1'.").arg(tagName));

    emitGitCommand(GitCommandText::checkoutTag(tagName));

    return GitResult(true, QVariant(), QString("Checked out tag '%1'").arg(tagName));
}

GitResult GitTag::remoteTags(const QString &remoteName, const QString &token)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "Repository not open");

    if (remoteName.isEmpty())
        return GitResult(false, QVariant(), "Remote name cannot be empty");

    QString authError;
    std::unique_ptr<IGitAuth> auth = GitRemote::authForRemote(activeRepo(), remoteName, token, false, &authError);
    if (!auth)
        return GitResult(false, QVariant(), authError);

    git_remote *remote = nullptr;
    if (git_remote_lookup(&remote, activeRepo(), remoteName.toUtf8().constData()) != 0)
        return GitResult(false, QVariant(), QString("Remote '%1' not found").arg(remoteName));

    git_fetch_options options;
    git_fetch_options_init(&options, GIT_FETCH_OPTIONS_VERSION);

    GitRepository::GitPayload payload { this, auth.get() };
    options.callbacks.payload = &payload;
    auth->applyFetch(options);

    int error = git_remote_connect(remote, GIT_DIRECTION_FETCH, &options.callbacks, &options.proxy_opts, nullptr);

    const git_remote_head **heads = nullptr;
    size_t count = 0;
    if (error == 0)
        error = git_remote_ls(&heads, &count, remote);

    // name -> commit; a peeled "^{}" entry wins over the tag object's own id
    QMap<QString, QString> commits;
    if (error == 0) {
        const QLatin1String prefix("refs/tags/");
        const QLatin1String peeled("^{}");

        for (size_t i = 0; i < count; ++i) {
            QString name = QString::fromUtf8(heads[i]->name);
            if (!name.startsWith(prefix))
                continue;

            name.remove(0, prefix.size());
            const bool isPeeled = name.endsWith(peeled);
            if (isPeeled)
                name.chop(peeled.size());

            if (isPeeled || !commits.contains(name)) {
                char oidStr[GIT_OID_HEXSZ + 1];
                git_oid_tostr(oidStr, sizeof(oidStr), &heads[i]->oid);
                commits.insert(name, QString::fromLatin1(oidStr));
            }
        }
    }

    const git_error *lastError = error != 0 ? git_error_last() : nullptr;
    const QString reason = lastError ? QString::fromUtf8(lastError->message) : QString("Unknown error");

    const QString url = QString::fromUtf8(git_remote_url(remote));
    git_remote_disconnect(remote);
    git_remote_free(remote);

    if (error != 0) {
        const auto *https = dynamic_cast<const GitHttpsAuth *>(auth.get());
        if (https && https->tokenRejected())
            return GitResult(false, QVariant(), GitHttpsAuth::rejectedTokenMessage(remoteName, url, false));

        return GitResult(false, QVariant(), reason);
    }

    QVariantList tags;
    for (auto it = commits.constBegin(); it != commits.constEnd(); ++it)
        tags.append(QVariantMap { { "name", it.key() }, { "commitId", it.value() } });

    emitGitCommand(GitCommandText::listRemoteTags(remoteName));

    return GitResult(true, tags);
}

GitResult GitTag::checkoutTree(git_object *commit, const QString &tagName)
{
    git_checkout_options opts = GIT_CHECKOUT_OPTIONS_INIT;
    opts.checkout_strategy = GIT_CHECKOUT_SAFE | GIT_CHECKOUT_RECREATE_MISSING;

    const int error = git_checkout_tree(activeRepo(), commit, &opts);
    if (error == GIT_OK)
        return GitResult(true);

    if (error == GIT_ECONFLICT)
        return GitResult(false, QVariant(),
                         QString("Local changes would be overwritten by checking out tag '%1'. "
                                 "Commit or stash them first.").arg(tagName));

    const git_error *lastError = git_error_last();
    const QString reason = lastError ? QString::fromUtf8(lastError->message) : QString();
    return GitResult(false, QVariant(), QString("Failed to checkout tag '%1': %2").arg(tagName, reason));
}

GitResult GitTag::uploadTagRefspec(const QString &remoteName, const QString &refspec, const QString &token)
{
    if (!m_currentRepo || !activeRepo())
        return GitResult(false, QVariant(), "Repository not open");

    if (remoteName.isEmpty())
        return GitResult(false, QVariant(), "Remote name cannot be empty");

    QString authError;
    std::unique_ptr<IGitAuth> auth = GitRemote::authForRemote(activeRepo(), remoteName, token, true, &authError);
    if (!auth)
        return GitResult(false, QVariant(), authError);

    git_remote *remote = nullptr;
    if (git_remote_lookup(&remote, activeRepo(), remoteName.toUtf8().constData()) != 0)
        return GitResult(false, QVariant(), QString("Remote '%1' not found").arg(remoteName));

    QByteArray refByte = refspec.toUtf8();
    char *spec = refByte.data();
    git_strarray array = { &spec, 1 };

    git_push_options options;
    git_push_options_init(&options, GIT_PUSH_OPTIONS_VERSION);

    GitRepository::GitPayload payload { this, auth.get() };
    options.callbacks.payload = &payload;
    auth->applyPush(options);

    int error = git_remote_upload(remote, &array, &options);

    const char *pushUrl = git_remote_pushurl(remote);
    const QString url = QString::fromUtf8(pushUrl && *pushUrl ? pushUrl : git_remote_url(remote));
    git_remote_free(remote);

    if (error != 0) {
        const auto *https = dynamic_cast<const GitHttpsAuth *>(auth.get());
        if (https && https->tokenRejected())
            return GitResult(false, QVariant(), GitHttpsAuth::rejectedTokenMessage(remoteName, url, true));

        const git_error *lastError = git_error_last();
        return GitResult(false, QVariant(), lastError ? QString::fromUtf8(lastError->message) : "Unknown error");
    }

    return GitResult(true);
}

int GitTag::tagForeachCallback(const char *name, git_oid *oid, void *payload)
{
    TagPayload *p = static_cast<TagPayload*>(payload);
    QVariantMap tagMap;

    QString fullPath = QString::fromUtf8(name);
    QString shortName = fullPath.startsWith("refs/tags/") ? fullPath.mid(10) : fullPath;

    tagMap["name"] = shortName;

    git_tag *tag = nullptr;
    if (git_tag_lookup(&tag, p->repo, oid) == 0) {
        tagMap["isAnnotated"] = true;
        tagMap["message"] = QString::fromUtf8(git_tag_message(tag));

        git_object *target = nullptr;
        if (git_tag_peel(&target, tag) == 0) {
            char oidStr[GIT_OID_HEXSZ + 1];
            git_oid_fmt(oidStr, git_object_id(target));
            oidStr[GIT_OID_HEXSZ] = '\0';
            tagMap["commitId"] = QString::fromUtf8(oidStr);
            git_object_free(target);
        }
        git_tag_free(tag);
    } else {
        char oidStr[GIT_OID_HEXSZ + 1];
        git_oid_fmt(oidStr, oid);
        oidStr[GIT_OID_HEXSZ] = '\0';

        tagMap["isAnnotated"] = false;
        tagMap["message"] = "";
        tagMap["commitId"] = QString::fromUtf8(oidStr);
    }

    p->list->append(tagMap);
    return 0;
}
