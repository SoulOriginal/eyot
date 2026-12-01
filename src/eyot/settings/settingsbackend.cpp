// SPDX-License-Identifier: GPL-3.0-or-later
#include "settingsbackend.h"

#include "../filewatch.h"
#include "../jsonfile.h"
#include "../plasmaglobals.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>

namespace Eyot {

namespace {

constexpr int kDebounceMs = 150;
const QString kDisabledSuffix = QStringLiteral(".disabled");

bool validPresetFile(const QString &file)
{
    static const QRegularExpression re(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}\\.json$"));
    return re.match(file).hasMatch() && !file.contains(QLatin1String(".."));
}

QString localPath(const QString &url)
{
    const QUrl u(url);
    if (u.isLocalFile())
        return u.toLocalFile();
    if (u.scheme().isEmpty() && url.startsWith(QLatin1Char('/')))
        return url;
    return {};
}

// Reads at most maxBytes; {ok, text} or {ok: false, error}.
QVariantMap readText(const QString &path, qint64 maxBytes)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), QCoreApplication::translate("Eyot::SettingsBackend", "cannot be read")}};
    const QByteArray data = f.read(maxBytes + 1);
    if (data.size() > maxBytes)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 QCoreApplication::translate("Eyot::SettingsBackend", "larger than %1 KiB").arg(maxBytes / 1024)}};
    return {{QStringLiteral("ok"), true}, {QStringLiteral("text"), QString::fromUtf8(data)}};
}

QString quoted(const QString &path)
{
    QString p = path;
    p.replace(QLatin1Char('\\'), QLatin1String("\\\\")).replace(QLatin1Char('"'), QLatin1String("\\\""));
    return QLatin1Char('"') + p + QLatin1Char('"');
}

} // namespace

SettingsBackend::SettingsBackend(const QString &configDir, QObject *parent)
    : QObject(parent)
    , m_dir(configDir.isEmpty() ? configDirectory() : configDir)
    , m_watch(new FileWatch(kDebounceMs, this))
    , m_plasma(new PlasmaGlobals(this))
{
    setStartupPaths({}, {}, {}, {});
    connect(m_watch, &FileWatch::changed, this, [this] {
        watch();
        Q_EMIT configChanged();
    });
    connect(m_plasma, &PlasmaGlobals::themeChanged, this, &SettingsBackend::plasmaChanged);
    connect(m_plasma, &PlasmaGlobals::animationFactorChanged, this, &SettingsBackend::plasmaChanged);
    m_plasma->loadNow();
    watch();
}

SettingsBackend::~SettingsBackend() = default;

void SettingsBackend::setStartupPaths(const QString &autostartDir, const QString &servicesDir,
                                      const QStringList &systemAutostartDirs, const QString &hostBinary)
{
    const QString config = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    const QString data = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    m_autostartDir = autostartDir.isEmpty() ? config + QStringLiteral("/autostart") : autostartDir;
    m_servicesDir = servicesDir.isEmpty() ? data + QStringLiteral("/dbus-1/services") : servicesDir;
    if (systemAutostartDirs.isEmpty() && autostartDir.isEmpty()) {
        m_systemAutostartDirs.clear();
        const QStringList dirs = QStandardPaths::standardLocations(QStandardPaths::GenericConfigLocation);
        for (const QString &d : dirs) {
            if (d != config)
                m_systemAutostartDirs.append(d + QStringLiteral("/autostart"));
        }
    } else {
        m_systemAutostartDirs = systemAutostartDirs;
    }
    m_hostBinary = hostBinary.isEmpty()
        ? QCoreApplication::applicationDirPath() + QStringLiteral("/" EYOT_HOST_BINARY)
        : hostBinary;
}

void SettingsBackend::watch()
{
    const QString presets = m_dir + QStringLiteral("/presets");
    QStringList files{m_dir + QStringLiteral("/settings.json")};
    const QStringList names = QDir(presets).entryList({QStringLiteral("*.json")}, QDir::Files);
    for (const QString &n : names)
        files.append(presets + QLatin1Char('/') + n);
    m_watch->setDirectories({m_dir, presets});
    m_watch->setFiles(files);
}

QString SettingsBackend::version() const
{
    return QStringLiteral(EYOT_VERSION);
}

QVariantMap SettingsBackend::plasmaTheme() const
{
    return m_plasma->theme();
}

qreal SettingsBackend::plasmaAnimationFactor() const
{
    return m_plasma->animationFactor();
}

bool SettingsBackend::spectrumToolFound() const
{
    return !QStandardPaths::findExecutable(QStringLiteral("cava")).isEmpty();
}

QVariantMap SettingsBackend::readAll() const
{
    QVariantMap out;
    const QString settingsPath = m_dir + QStringLiteral("/settings.json");
    if (QFileInfo(settingsPath).isFile()) {
        const QVariantMap r = readText(settingsPath, kMaxFileBytes);
        // An unreadable file is shown like a broken one: its text is not JSON.
        out.insert(QStringLiteral("settingsText"),
                   r.value(QStringLiteral("ok")).toBool() ? r.value(QStringLiteral("text")).toString()
                                                          : QStringLiteral("<%1>").arg(r.value(QStringLiteral("error")).toString()));
    } else {
        out.insert(QStringLiteral("settingsText"), QVariant::fromValue(nullptr));
    }

    QVariantList builtins;
    const QStringList shipped = QDir(QStringLiteral(":/presets")).entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
    for (const QString &f : shipped) {
        const QVariantMap r = readText(QStringLiteral(":/presets/") + f, kMaxFileBytes);
        if (r.value(QStringLiteral("ok")).toBool())
            builtins.append(r.value(QStringLiteral("text")));
    }
    out.insert(QStringLiteral("builtinTexts"), builtins);

    QVariantList files;
    const QDir dir(m_dir + QStringLiteral("/presets"));
    const QStringList names = dir.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
    for (const QString &n : names) {
        const QVariantMap r = readText(dir.absoluteFilePath(n), kMaxFileBytes);
        QVariantMap e{{QStringLiteral("file"), n}};
        if (r.value(QStringLiteral("ok")).toBool())
            e.insert(QStringLiteral("text"), r.value(QStringLiteral("text")));
        else
            e.insert(QStringLiteral("error"), r.value(QStringLiteral("error")));
        files.append(e);
    }
    out.insert(QStringLiteral("presetFiles"), files);
    return out;
}

QString SettingsBackend::writeText(const QString &path, const QString &text, bool privateFile)
{
    const QByteArray data = text.toUtf8();
    if (data.size() > kMaxFileBytes)
        return tr("larger than %1 KiB").arg(kMaxFileBytes / 1024);
    const QString dir = QFileInfo(path).absolutePath();
    if (!QFileInfo(dir).isDir()) {
        if (!QDir().mkpath(dir))
            return tr("cannot create %1").arg(dir);
        if (privateFile)
            QFile::setPermissions(dir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return tr("cannot write %1").arg(QFileInfo(path).fileName());
    file.setPermissions(privateFile ? (QFileDevice::ReadOwner | QFileDevice::WriteOwner)
                                    : (QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadGroup
                                       | QFileDevice::ReadOther));
    file.write(data);
    if (!file.commit())
        return tr("cannot write %1").arg(QFileInfo(path).fileName());
    return {};
}

QString SettingsBackend::writeSettings(const QString &text)
{
    return writeText(m_dir + QStringLiteral("/settings.json"), text, true);
}

QString SettingsBackend::writePreset(const QString &file, const QString &text)
{
    if (!validPresetFile(file))
        return tr("invalid preset file name");
    return writeText(m_dir + QStringLiteral("/presets/") + file, text, true);
}

QString SettingsBackend::removePreset(const QString &file)
{
    if (!validPresetFile(file))
        return tr("invalid preset file name");
    const QString path = m_dir + QStringLiteral("/presets/") + file;
    if (QFileInfo::exists(path) && !QFile::remove(path))
        return tr("cannot remove %1").arg(file);
    return {};
}

QVariantMap SettingsBackend::readFile(const QString &url) const
{
    const QString path = localPath(url);
    if (path.isEmpty() || !QFileInfo(path).isFile())
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), tr("not a local file")}};
    return readText(path, kMaxFileBytes);
}

QString SettingsBackend::writeFile(const QString &url, const QString &text)
{
    const QString path = localPath(url);
    if (path.isEmpty())
        return tr("not a local file");
    return writeText(path, text, false);
}

// ---- start-up files ---------------------------------------------------------------

QString SettingsBackend::autostartPath() const
{
    return m_autostartDir + QStringLiteral("/" EYOT_APP_ID ".desktop");
}

QString SettingsBackend::servicePath() const
{
    return m_servicesDir + QStringLiteral("/" EYOT_APP_ID ".service");
}

// The same content as packaging/desktop/*.autostart.desktop.in and packaging/dbus/*.service.in.
QString SettingsBackend::autostartContent() const
{
    return QStringLiteral("[Desktop Entry]\nType=Application\nName=Eyot\n"
                          "Comment=Live island-style indicator at the top of the screen\n"
                          "Exec=%1\nIcon=" EYOT_APP_ID "\nOnlyShowIn=KDE;\nNoDisplay=true\nStartupNotify=false\n")
        .arg(quoted(m_hostBinary));
}

QString SettingsBackend::serviceContent() const
{
    return QStringLiteral("[D-Bus Service]\nName=" EYOT_DBUS_NAME "\nExec=%1\n").arg(quoted(m_hostBinary));
}

static bool hiddenOverride(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return false;
    return QString::fromUtf8(f.read(4096)).contains(QRegularExpression(QStringLiteral("^Hidden=true$"),
                                                                       QRegularExpression::MultilineOption));
}

QVariantMap SettingsBackend::startupState() const
{
    bool system = false;
    for (const QString &d : m_systemAutostartDirs)
        system = system || QFileInfo::exists(d + QStringLiteral("/" EYOT_APP_ID ".desktop"));
    const bool user = QFileInfo::exists(autostartPath());
    const bool autostart = user ? !hiddenOverride(autostartPath()) : system;
    bool dbusSystem = false;
    const QStringList dataDirs = QStandardPaths::standardLocations(QStandardPaths::GenericDataLocation);
    for (const QString &d : dataDirs) {
        const QString p = d + QStringLiteral("/dbus-1/services/" EYOT_APP_ID ".service");
        if (p != servicePath() && QFileInfo::exists(p))
            dbusSystem = true;
    }
    return {{QStringLiteral("autostart"), autostart},
            {QStringLiteral("dbusActivation"), QFileInfo::exists(servicePath()) || dbusSystem},
            {QStringLiteral("autostartSystem"), system},
            {QStringLiteral("dbusSystem"), dbusSystem}};
}

// Turning a file off renames it to "<name>.disabled" (ignored by the readers of both
// directories), so turning it on again restores exactly what the installer wrote. A system-wide
// autostart entry is hidden with a user override (Hidden=true).
QString SettingsBackend::setStartup(const QString &kind, bool enabled)
{
    const bool autostart = kind == QLatin1String("autostart");
    if (!autostart && kind != QLatin1String("dbusActivation"))
        return tr("unknown start-up file");
    const QString path = autostart ? autostartPath() : servicePath();
    const QString parked = path + kDisabledSuffix;
    const QVariantMap st = startupState();
    const bool system = st.value(autostart ? QStringLiteral("autostartSystem") : QStringLiteral("dbusSystem")).toBool();
    QString error;
    if (enabled) {
        if (QFileInfo::exists(path) && autostart && hiddenOverride(path)) {
            QFile::remove(path);
            if (QFileInfo::exists(parked))
                QFile::rename(parked, path);
            else if (!system)
                error = writeText(path, autostartContent(), false);
        } else if (!QFileInfo::exists(path)) {
            if (QFileInfo::exists(parked))
                error = QFile::rename(parked, path) ? QString() : tr("cannot restore %1").arg(path);
            else if (!system)
                error = writeText(path, autostart ? autostartContent() : serviceContent(), false);
        }
    } else {
        if (QFileInfo::exists(path) && !(autostart && hiddenOverride(path))) {
            QFile::remove(parked);
            if (!QFile::rename(path, parked))
                error = tr("cannot turn off %1").arg(path);
        }
        if (error.isEmpty() && system) {
            if (autostart)
                error = writeText(path, QStringLiteral("[Desktop Entry]\nHidden=true\n"), false);
            else
                error = tr("D-Bus activation is installed system-wide and cannot be turned off per user");
        }
    }
    if (!autostart && error.isEmpty()) {
        // dbus-broker reads service directories only on ReloadConfig.
        QDBusConnection::sessionBus().asyncCall(QDBusMessage::createMethodCall(
            QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
            QStringLiteral("org.freedesktop.DBus"), QStringLiteral("ReloadConfig")));
    }
    return error;
}

void SettingsBackend::refreshHost()
{
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral(EYOT_DBUS_NAME), QStringLiteral(EYOT_DBUS_PATH),
                                                       QStringLiteral(EYOT_DBUS_INTERFACE),
                                                       QStringLiteral("GetCapabilities"));
    // Never start the host just to ask (no D-Bus activation from the settings window).
    call.setAutoStartService(false);
    auto *w = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(call, 3000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *watcher) {
        const QDBusPendingReply<QVariantMap> reply = *watcher;
        watcher->deleteLater();
        m_hostRunning = !reply.isError();
        m_hostFeatures = reply.isError() ? QStringList() : reply.value().value(QStringLiteral("features")).toStringList();
        // The host replaces this file when it starts and whenever a source reports something.
        QVariantMap diagnostics;
        m_hostReports = m_hostRunning
                && readJsonObject(stateDirectory() + QStringLiteral("/diagnostics.json"), kMaxFileBytes, &diagnostics, nullptr)
            ? diagnostics.value(QStringLiteral("reports")).toStringList()
            : QStringList();
        Q_EMIT hostChanged();
    });
}

} // namespace Eyot
