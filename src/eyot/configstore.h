// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QFutureWatcher>
#include <QHash>
#include <QObject>
#include <QStringList>
#include <QVariantMap>

namespace Eyot {

class FileWatch;

// Reads ~/.config/eyot/settings.json and presets/*.json and follows them live.
// The host only reads them; the settings process is
// the single writer and saves atomically.
//
// Files are parsed with a 64 KiB limit; a file that does not parse is not
// applied, the last good content stays in force and a diagnostic is kept.
// Schema validation and migration happen in schema.mjs, on the data given here.
// After start-up every read runs on a worker thread.
class ConfigStore : public QObject
{
    Q_OBJECT
public:
    struct PresetFile {
        QString path;
        QString id;
        QVariantMap data;
    };
    struct ReadResult {
        bool settingsPresent = false;
        bool settingsOk = true;
        QVariantMap settings;
        QString settingsError;
        QList<PresetFile> presets;     // parsed user presets
        QStringList presetFiles;       // every *.json found
        QHash<QString, QString> presetErrors;  // path -> error
    };

    explicit ConfigStore(QObject *parent = nullptr);
    ~ConfigStore() override;

    static constexpr qint64 kMaxFileBytes = 64 * 1024;
    static ReadResult read(const QString &configDir);
    static QStringList builtinPresetIds();

    void loadNow();

    QString configDir() const { return m_dir; }
    QVariantMap settings() const { return m_settings; }
    QVariantMap presets() const { return m_presets; }
    QStringList diagnostics() const { return m_diagnostics; }

Q_SIGNALS:
    void settingsChanged();
    void presetsChanged();
    void diagnosticsChanged();

private:
    void reloadAsync();
    void apply(const ReadResult &r);
    void loadBuiltins();

    QString m_dir;
    FileWatch *m_watch = nullptr;
    QFutureWatcher<ReadResult> m_future;
    bool m_reloadPending = false;

    QVariantMap m_builtins;                  // id -> preset
    QHash<QString, PresetFile> m_lastGood;   // path -> last good user preset
    QVariantMap m_settings;
    QVariantMap m_presets;
    QStringList m_diagnostics;
};

} // namespace Eyot
