// SPDX-License-Identifier: GPL-3.0-or-later
#include "configstore.h"

#include "filewatch.h"
#include "jsonfile.h"

#include <QDebug>
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
#include <QtConcurrent/QtConcurrentRun>

namespace Eyot {

namespace {

constexpr int kDebounceMs = 150;

bool validPresetId(const QString &id)
{
    static const QRegularExpression re(QStringLiteral("^[a-z0-9-]{1,40}$"));
    return re.match(id).hasMatch();
}

QString presetIdFor(const QString &path, const QVariantMap &data)
{
    const QVariant id = data.value(QStringLiteral("id"));
    if (id.metaType().id() == QMetaType::QString && validPresetId(id.toString()))
        return id.toString();
    return QFileInfo(path).completeBaseName();
}

} // namespace

ConfigStore::ConfigStore(QObject *parent)
    : QObject(parent)
    , m_dir(configDirectory())
    , m_watch(new FileWatch(kDebounceMs, this))
{
    loadBuiltins();
    connect(m_watch, &FileWatch::changed, this, &ConfigStore::reloadAsync);
    connect(&m_future, &QFutureWatcher<ReadResult>::finished, this, [this] {
        apply(m_future.result());
        if (m_reloadPending) {
            m_reloadPending = false;
            reloadAsync();
        }
    });
}

ConfigStore::~ConfigStore()
{
    m_future.waitForFinished();
}

QStringList ConfigStore::builtinPresetIds()
{
    QStringList ids;
    const QStringList files = QDir(QStringLiteral(":/presets")).entryList({QStringLiteral("*.json")}, QDir::Files);
    for (const QString &f : files) {
        QVariantMap data;
        const QString path = QStringLiteral(":/presets/") + f;
        if (readJsonObject(path, kMaxFileBytes, &data, nullptr))
            ids.append(presetIdFor(path, data));
    }
    ids.sort();
    return ids;
}

void ConfigStore::loadBuiltins()
{
    const QStringList files = QDir(QStringLiteral(":/presets")).entryList({QStringLiteral("*.json")}, QDir::Files);
    for (const QString &f : files) {
        const QString path = QStringLiteral(":/presets/") + f;
        QVariantMap data;
        QString error;
        if (!readJsonObject(path, kMaxFileBytes, &data, &error)) {
            qWarning("eyot: built-in preset %s: %s", qPrintable(f), qPrintable(error));
            continue;
        }
        data.insert(QStringLiteral("builtin"), true);
        m_builtins.insert(presetIdFor(path, data), data);
    }
}

ConfigStore::ReadResult ConfigStore::read(const QString &configDir)
{
    ReadResult r;
    const QString settingsPath = configDir + QStringLiteral("/settings.json");
    if (QFileInfo(settingsPath).isFile()) {
        r.settingsPresent = true;
        QString error;
        r.settingsOk = readJsonObject(settingsPath, kMaxFileBytes, &r.settings, &error);
        if (!r.settingsOk)
            r.settingsError = error;
    }

    const QDir presetDir(configDir + QStringLiteral("/presets"));
    const QStringList files = presetDir.entryList({QStringLiteral("*.json")}, QDir::Files | QDir::Readable, QDir::Name);
    for (const QString &f : files) {
        const QString path = presetDir.absoluteFilePath(f);
        r.presetFiles.append(path);
        QVariantMap data;
        QString error;
        if (!readJsonObject(path, kMaxFileBytes, &data, &error)) {
            r.presetErrors.insert(path, error);
            continue;
        }
        r.presets.append({path, presetIdFor(path, data), data});
    }
    return r;
}

void ConfigStore::loadNow()
{
    apply(read(m_dir));
}

void ConfigStore::reloadAsync()
{
    if (m_future.isRunning()) {
        m_reloadPending = true;
        return;
    }
    m_future.setFuture(QtConcurrent::run(&ConfigStore::read, m_dir));
}

void ConfigStore::apply(const ReadResult &r)
{
    QStringList diagnostics;

    // Settings: a missing file means defaults; a broken one keeps the last good.
    QVariantMap settings = m_settings;
    if (!r.settingsPresent) {
        settings.clear();
    } else if (r.settingsOk) {
        settings = r.settings;
    } else {
        diagnostics.append(QStringLiteral("settings.json: %1; the previous settings stay in force").arg(r.settingsError));
    }

    // User presets: parsed files replace their last good version; files that
    // do not parse keep it; removed files disappear.
    QHash<QString, PresetFile> good;
    for (const PresetFile &p : r.presets)
        good.insert(p.path, p);
    for (auto it = r.presetErrors.cbegin(); it != r.presetErrors.cend(); ++it) {
        diagnostics.append(QStringLiteral("presets/%1: %2").arg(QFileInfo(it.key()).fileName(), it.value()));
        if (m_lastGood.contains(it.key()))
            good.insert(it.key(), m_lastGood.value(it.key()));
    }
    m_lastGood = good;

    QVariantMap presets = m_builtins;
    QStringList paths = good.keys();
    paths.sort();
    for (const QString &path : std::as_const(paths)) {
        const PresetFile &p = good[path];
        const QString name = QFileInfo(path).fileName();
        if (m_builtins.contains(p.id)) {
            diagnostics.append(QStringLiteral("presets/%1: the id \"%2\" belongs to a built-in preset; ignored").arg(name, p.id));
            continue;
        }
        if (presets.contains(p.id)) {
            diagnostics.append(QStringLiteral("presets/%1: duplicate id \"%2\"; ignored").arg(name, p.id));
            continue;
        }
        QVariantMap data = p.data;
        data.insert(QStringLiteral("id"), p.id);
        data.insert(QStringLiteral("builtin"), false);
        presets.insert(p.id, data);
    }

    // Watch the directory, the presets directory and every file in them, so
    // that both atomic saves and in-place writes are seen.
    QStringList files{m_dir + QStringLiteral("/settings.json")};
    files += r.presetFiles;
    m_watch->setDirectories({m_dir, m_dir + QStringLiteral("/presets")});
    m_watch->setFiles(files);

    const bool settingsDiffer = settings != m_settings;
    const bool presetsDiffer = presets != m_presets;
    const bool diagnosticsDiffer = diagnostics != m_diagnostics;
    m_settings = settings;
    m_presets = presets;
    m_diagnostics = diagnostics;
    for (const QString &d : std::as_const(diagnostics)) {
        if (diagnosticsDiffer)
            qWarning("eyot: %s", qPrintable(d));
    }
    if (settingsDiffer)
        Q_EMIT settingsChanged();
    if (presetsDiffer)
        Q_EMIT presetsChanged();
    if (diagnosticsDiffer)
        Q_EMIT diagnosticsChanged();
}

} // namespace Eyot
