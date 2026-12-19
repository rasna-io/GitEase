#include <QtTest/QtTest>
#include <QDir>
#include <QFile>
#include <QTemporaryDir>

#include <git2.h>

#include "Git/GitResult.h"
#include "Git/GitStatus.h"
#include "Git/GitTag.h"
#include "Git/Models/Repository.h"

namespace {

bool writeTextFile(const QString& filePath, const QByteArray& payload)
{
    QFile file(filePath);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    return file.write(payload) == payload.size();
}

//! Line endings normalized, since checkout honours the user's core.autocrlf.
QByteArray readTextFile(const QString& filePath)
{
    QFile file(filePath);
    return file.open(QIODevice::ReadOnly) ? file.readAll().replace("\r\n", "\n") : QByteArray();
}

QString workdirOf(git_repository* repo)
{
    return QDir::fromNativeSeparators(QString::fromUtf8(git_repository_workdir(repo)));
}

//! Commits files (path -> content) on top of HEAD, or as the first commit; returns its id.
QString commitFiles(git_repository* repo, const QMap<QString, QByteArray>& files, const char* message)
{
    git_index* index = nullptr;
    if (git_repository_index(&index, repo) != GIT_OK)
        return {};

    for (auto it = files.constBegin(); it != files.constEnd(); ++it) {
        if (!writeTextFile(workdirOf(repo) + "/" + it.key(), it.value())
            || git_index_add_bypath(index, it.key().toUtf8().constData()) != GIT_OK) {
            git_index_free(index);
            return {};
        }
    }

    git_oid treeOid;
    const bool indexOk = git_index_write(index) == GIT_OK && git_index_write_tree(&treeOid, index) == GIT_OK;
    git_index_free(index);
    if (!indexOk)
        return {};

    git_tree* tree = nullptr;
    git_signature* signature = nullptr;
    git_commit* parent = nullptr;
    git_oid parentOid;
    const bool hasParent = git_reference_name_to_id(&parentOid, repo, "HEAD") == GIT_OK
                           && git_commit_lookup(&parent, repo, &parentOid) == GIT_OK;

    git_oid commitOid;
    const bool ok = git_tree_lookup(&tree, repo, &treeOid) == GIT_OK
                    && git_signature_now(&signature, "GitEase Tests", "tests@gitease.local") == GIT_OK
                    && git_commit_create_v(&commitOid, repo, "HEAD", signature, signature, nullptr,
                                           message, tree, hasParent ? 1 : 0, parent) == GIT_OK;

    git_commit_free(parent);
    git_signature_free(signature);
    git_tree_free(tree);
    if (!ok)
        return {};

    char hash[GIT_OID_HEXSZ + 1];
    git_oid_tostr(hash, sizeof(hash), &commitOid);
    return QString::fromLatin1(hash);
}

QString headOid(git_repository* repo)
{
    git_oid oid;
    if (git_reference_name_to_id(&oid, repo, "HEAD") != GIT_OK)
        return {};
    char hash[GIT_OID_HEXSZ + 1];
    git_oid_tostr(hash, sizeof(hash), &oid);
    return QString::fromLatin1(hash);
}

//! A repository with "v1" tagged on the first commit and a second commit on top of it.
struct TaggedRepo
{
    QTemporaryDir   dir;
    git_repository* repo = nullptr;
    QString         firstCommit;
    QString         secondCommit;
};

bool initTaggedRepo(TaggedRepo& fixture, bool annotated)
{
    if (!fixture.dir.isValid()
        || git_repository_init(&fixture.repo, fixture.dir.path().toUtf8().constData(), 0) != GIT_OK)
        return false;

    fixture.firstCommit = commitFiles(fixture.repo, { { "a.txt", "1\n" } }, "first");
    if (fixture.firstCommit.isEmpty())
        return false;

    git_oid firstOid;
    git_object* target = nullptr;
    if (git_oid_fromstr(&firstOid, fixture.firstCommit.toLatin1().constData()) != GIT_OK
        || git_object_lookup(&target, fixture.repo, &firstOid, GIT_OBJECT_COMMIT) != GIT_OK)
        return false;

    git_oid tagOid;
    int error = GIT_OK;
    if (annotated) {
        git_signature* signature = nullptr;
        error = git_signature_now(&signature, "GitEase Tests", "tests@gitease.local");
        if (error == GIT_OK)
            error = git_tag_create(&tagOid, fixture.repo, "v1", target, signature, "release 1", 0);
        git_signature_free(signature);
    } else {
        error = git_tag_create_lightweight(&tagOid, fixture.repo, "v1", target, 0);
    }
    git_object_free(target);
    if (error != GIT_OK)
        return false;

    fixture.secondCommit = commitFiles(fixture.repo, { { "a.txt", "2\n" } }, "second");
    return !fixture.secondCommit.isEmpty();
}

}  // namespace

class TestGitTag : public QObject
{
    Q_OBJECT

private slots:
    void initTestCase() { QVERIFY(git_libgit2_init() >= 0); }
    void cleanupTestCase() { git_libgit2_shutdown(); }

    void checkoutFailsWithoutRepository()
    {
        GitTag tag;
        QVERIFY(!tag.checkout("v1").success());
    }

    void checkoutDetachesHeadAtTag_data()
    {
        QTest::addColumn<bool>("annotated");
        QTest::newRow("lightweight") << false;
        QTest::newRow("annotated")   << true;
    }

    void checkoutDetachesHeadAtTag()
    {
        QFETCH(bool, annotated);

        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, annotated));

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        QStringList commands;
        connect(&controller, &IGitController::gitCommandGenerated, this,
                [&commands](const QString& command) { commands << command; });

        GitResult result = controller.checkout("v1");
        QVERIFY2(result.success(), qPrintable(result.errorMessage()));

        QCOMPARE(git_repository_head_detached(fixture.repo), 1);
        QCOMPARE(headOid(fixture.repo), fixture.firstCommit);
        QCOMPARE(readTextFile(workdirOf(fixture.repo) + "/a.txt"), QByteArray("1\n"));
        QCOMPARE(commands, QStringList { "git checkout --detach \"tags/v1\"" });
    }

    void checkoutKeepsNonConflictingChanges()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, false));
        QVERIFY(writeTextFile(workdirOf(fixture.repo) + "/notes.txt", "draft\n"));

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        QVERIFY(controller.checkout("v1").success());
        QCOMPARE(headOid(fixture.repo), fixture.firstCommit);
        QCOMPARE(readTextFile(workdirOf(fixture.repo) + "/notes.txt"), QByteArray("draft\n"));
    }

    void checkoutRefusesToOverwriteLocalChanges()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, false));
        QVERIFY(writeTextFile(workdirOf(fixture.repo) + "/a.txt", "local edit\n"));

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        GitResult result = controller.checkout("v1");
        QVERIFY(!result.success());
        QVERIFY(result.errorMessage().contains("Local changes"));

        QCOMPARE(git_repository_head_detached(fixture.repo), 0);
        QCOMPARE(headOid(fixture.repo), fixture.secondCommit);
        QCOMPARE(readTextFile(workdirOf(fixture.repo) + "/a.txt"), QByteArray("local edit\n"));
    }

    void checkoutFailsForMissingTag()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, false));

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        QVERIFY(!controller.checkout("v9").success());
        QCOMPARE(headOid(fixture.repo), fixture.secondCommit);
    }

    void checkoutOfRemoteOnlyTagDetachesAtItsCommit()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, true));
        QCOMPARE(git_tag_delete(fixture.repo, "v1"), GIT_OK);

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        QStringList commands;
        connect(&controller, &IGitController::gitCommandGenerated, this,
                [&commands](const QString& command) { commands << command; });

        // Without the commit there is nothing to check out
        QVERIFY(!controller.checkout("v1").success());

        // A commit this repository doesn't have asks for a fetch
        GitResult missing = controller.checkout("v1", QString(40, 'a'));
        QVERIFY(!missing.success());
        QVERIFY(missing.errorMessage().contains("Fetch first"));
        QCOMPARE(headOid(fixture.repo), fixture.secondCommit);

        GitResult result = controller.checkout("v1", fixture.firstCommit);
        QVERIFY2(result.success(), qPrintable(result.errorMessage()));
        QCOMPARE(git_repository_head_detached(fixture.repo), 1);
        QCOMPARE(headOid(fixture.repo), fixture.firstCommit);
        QCOMPARE(readTextFile(workdirOf(fixture.repo) + "/a.txt"), QByteArray("1\n"));
        QCOMPARE(commands, QStringList { "git checkout --detach \"" + fixture.firstCommit + "\"" });
    }

    void remoteTagsFailsWithoutRepository()
    {
        GitTag tag;
        QVERIFY(!tag.remoteTags("origin").success());
    }

    void remoteTagsListsTheRemotesTagsWithTheirCommits()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, true));

        // A bare remote with "v1" (annotated, so it also lists "v1^{}") and a lightweight "v2"
        QTemporaryDir remoteDir;
        QVERIFY(remoteDir.isValid());
        git_repository* bare = nullptr;
        QCOMPARE(git_repository_init(&bare, remoteDir.path().toUtf8().constData(), 1), GIT_OK);
        git_repository_free(bare);

        git_remote* remote = nullptr;
        QCOMPARE(git_remote_create(&remote, fixture.repo, "origin", remoteDir.path().toUtf8().constData()), GIT_OK);

        git_oid secondOid;
        git_object* second = nullptr;
        git_oid tagOid;
        QCOMPARE(git_oid_fromstr(&secondOid, fixture.secondCommit.toLatin1().constData()), GIT_OK);
        QCOMPARE(git_object_lookup(&second, fixture.repo, &secondOid, GIT_OBJECT_COMMIT), GIT_OK);
        QCOMPARE(git_tag_create_lightweight(&tagOid, fixture.repo, "v2", second, 0), GIT_OK);

        char v1[] = "refs/tags/v1:refs/tags/v1";
        char v2[] = "refs/tags/v2:refs/tags/v2";
        char* specs[] = { v1, v2 };
        git_strarray refspecs = { specs, 2 };
        const int pushed = git_remote_push(remote, &refspecs, nullptr);
        git_remote_free(remote);
        QCOMPARE(pushed, GIT_OK);

        // A tag that was never pushed must not show up
        const int localOnly = git_tag_create_lightweight(&tagOid, fixture.repo, "local-only", second, 0);
        git_object_free(second);
        QCOMPARE(localOnly, GIT_OK);

        Repository wrapper(fixture.repo);
        GitTag controller;
        controller.setCurrentRepo(&wrapper);

        QStringList commands;
        connect(&controller, &IGitController::gitCommandGenerated, this,
                [&commands](const QString& command) { commands << command; });

        GitResult result = controller.remoteTags("origin");
        QVERIFY2(result.success(), qPrintable(result.errorMessage()));

        // The annotated "v1" resolves to its commit, not to the tag object
        const QVariantList tags = result.data().toList();
        QCOMPARE(tags.size(), 2);
        QCOMPARE(tags[0].toMap().value("name").toString(),     QString("v1"));
        QCOMPARE(tags[0].toMap().value("commitId").toString(), fixture.firstCommit);
        QCOMPARE(tags[1].toMap().value("name").toString(),     QString("v2"));
        QCOMPARE(tags[1].toMap().value("commitId").toString(), fixture.secondCommit);
        QCOMPARE(commands, QStringList { "git ls-remote --tags \"origin\"" });

        QVERIFY(!controller.remoteTags("missing").success());
    }

    void uncommittedChangesIgnoreUntrackedFiles()
    {
        TaggedRepo fixture;
        QVERIFY(initTaggedRepo(fixture, false));

        Repository wrapper(fixture.repo);
        GitStatus status;
        status.setCurrentRepo(&wrapper);
        QVERIFY(!status.hasUncommittedChanges());

        QVERIFY(writeTextFile(workdirOf(fixture.repo) + "/untracked.txt", "new\n"));
        QVERIFY(!status.hasUncommittedChanges());

        QVERIFY(writeTextFile(workdirOf(fixture.repo) + "/a.txt", "edited\n"));
        QVERIFY(status.hasUncommittedChanges());
    }
};

QTEST_MAIN(TestGitTag)
#include "TestGitTag.moc"
