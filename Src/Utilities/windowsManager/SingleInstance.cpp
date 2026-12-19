#include "SingleInstance.hpp"

#include <kdsingleapplication.h>

#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QGuiApplication>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTimer>

#include <utility>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace {

const QString kInstanceName = QStringLiteral("GitEase");

constexpr int kSendTimeoutMs        = 10000;
constexpr int kTakeOverIntervalMs   = 2000;
constexpr int kMaxMessageBytes      = 64 * 1024;
constexpr int kMaxArguments         = 16;
constexpr int kMaxArgumentLength    = 4096;

const QString kNewWindowFlag = QStringLiteral("--new-window");
const QString kStashPrefix   = QStringLiteral("--stash=");
const QString kArgsKey       = QStringLiteral("args");

bool hasPathArgument(const QStringList &arguments)
{
    for (const QString &argument : arguments) {
        if (argument.startsWith(QLatin1String("--path=")))
            return true;
    }
    return false;
}

} // namespace

SingleInstance *SingleInstance::s_instance = nullptr;

SingleInstance::SingleInstance(QObject *parent)
    : QObject(parent)
{
}

SingleInstance::~SingleInstance()
{
    if (s_instance == this)
        s_instance = nullptr;
}

SingleInstance *SingleInstance::instance()
{
    if (!s_instance)
        s_instance = new SingleInstance;

    return s_instance;
}

SingleInstance *SingleInstance::create(QQmlEngine *, QJSEngine *)
{
    QJSEngine::setObjectOwnership(instance(), QJSEngine::CppOwnership);
    return instance();
}

bool SingleInstance::newWindowRequested(const QStringList &arguments)
{
    return arguments.contains(kNewWindowFlag);
}

bool SingleInstance::stashWindowRequested(const QStringList &arguments)
{
    for (const QString &argument : arguments) {
        if (argument.startsWith(kStashPrefix))
            return true;
    }
    return false;
}

bool SingleInstance::wantsForwarding(const QStringList &arguments)
{
    return !newWindowRequested(arguments) && !stashWindowRequested(arguments)
           && hasPathArgument(arguments);
}

QByteArray SingleInstance::encodeCommand(const QStringList &arguments)
{
    return QJsonDocument(QJsonObject{{kArgsKey, QJsonArray::fromStringList(arguments)}})
        .toJson(QJsonDocument::Compact);
}

std::optional<QStringList> SingleInstance::decodeCommand(const QByteArray &message)
{
    if (message.size() > kMaxMessageBytes)
        return std::nullopt;

    const QJsonDocument document = QJsonDocument::fromJson(message);
    if (!document.isObject())
        return std::nullopt;

    const QJsonValue value = document.object().value(kArgsKey);
    if (!value.isArray())
        return std::nullopt;

    const QJsonArray list = value.toArray();
    if (list.isEmpty() || list.size() > kMaxArguments)
        return std::nullopt;

    QStringList arguments;
    for (const QJsonValue &item : list) {
        const QString argument = item.toString();
        if (!item.isString() || !argument.startsWith(QLatin1String("--"))
            || argument.size() > kMaxArgumentLength)
            return std::nullopt;
        arguments.append(argument);
    }
    return arguments;
}

std::unique_ptr<KDSingleApplication> SingleInstance::makeSingleApplication()
{
    return std::make_unique<KDSingleApplication>(
        kInstanceName,
        KDSingleApplication::Option::IncludeUsernameInSocketName
            | KDSingleApplication::Option::IncludeSessionInSocketName);
}

bool SingleInstance::handOverOrStart(const QStringList &arguments)
{
    if (stashWindowRequested(arguments))
        return false;

    connect(qApp, &QCoreApplication::aboutToQuit, this, [this]() {
        m_quitting = true;
        if (m_takeOverTimer)
            m_takeOverTimer->stop();
        releaseMainInstance();
    });

    std::unique_ptr<KDSingleApplication> singleApplication = makeSingleApplication();

    if (singleApplication->isPrimaryInstance()) {
        becomeMainInstance(std::move(singleApplication));
        return false;
    }

    if (wantsForwarding(arguments)) {
#ifdef Q_OS_WIN
        AllowSetForegroundWindow(ASFW_ANY);
#endif
        if (singleApplication->sendMessageWithTimeout(encodeCommand(arguments.mid(1)), kSendTimeoutMs))
            return true;
    }

    startTakeOverAttempts();
    return false;
}

bool SingleInstance::isMainInstance() const
{
    return m_singleApplication && m_singleApplication->isPrimaryInstance();
}

void SingleInstance::becomeMainInstance(std::unique_ptr<KDSingleApplication> singleApplication)
{
    m_singleApplication = std::move(singleApplication);
    connect(m_singleApplication.get(), &KDSingleApplication::messageReceived,
            this, &SingleInstance::onMessageReceived);

    if (m_takeOverTimer)
        m_takeOverTimer->stop();
}

void SingleInstance::releaseMainInstance()
{
    m_singleApplication.reset();
}

void SingleInstance::startTakeOverAttempts()
{
    if (!m_takeOverTimer) {
        m_takeOverTimer = new QTimer(this);
        m_takeOverTimer->setInterval(kTakeOverIntervalMs);
        connect(m_takeOverTimer, &QTimer::timeout, this, &SingleInstance::tryTakeOver);

        if (qGuiApp) {
            connect(qGuiApp, &QGuiApplication::applicationStateChanged,
                    this, [this](Qt::ApplicationState state) {
                        if (state == Qt::ApplicationActive)
                            tryTakeOver();
                    });
        }
    }

    m_takeOverTimer->start();
}

void SingleInstance::tryTakeOver()
{
    if (m_quitting || isMainInstance())
        return;

    std::unique_ptr<KDSingleApplication> attempt = makeSingleApplication();
    if (!attempt->isPrimaryInstance())
        return;

    becomeMainInstance(std::move(attempt));
}

void SingleInstance::markReady()
{
    m_ready = true;

    const QList<QStringList> pending = std::exchange(m_pending, {});
    for (const QStringList &arguments : pending)
        emit commandReceived(arguments);
}

void SingleInstance::onMessageReceived(const QByteArray &message)
{
    const std::optional<QStringList> arguments = decodeCommand(message);
    if (!arguments)
        return;

    if (m_ready)
        emit commandReceived(*arguments);
    else
        m_pending.append(*arguments);
}

void SingleInstance::openInGitEase(const QString &path, const QString &page)
{
    QStringList arguments;
    if (!page.isEmpty())
        arguments << QStringLiteral("--page=") + page;
    arguments << QStringLiteral("--path=") + QDir::toNativeSeparators(path);

#ifdef Q_OS_WIN
    // That launch hands its command to the running GitEase, which may then come to the front.
    AllowSetForegroundWindow(ASFW_ANY);
#endif
    QProcess::startDetached(QCoreApplication::applicationFilePath(), arguments);
}
