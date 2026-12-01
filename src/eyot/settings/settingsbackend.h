// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QStringList>
#include <QVariantMap>

namespace Eyot {

class FileWatch;
class PlasmaGlobals;

// What the settings window (qml/settings) needs from C++: reading the
// configuration as text (validation is schema.mjs's), atomic writes of settings.json and user
// presets — the settings process is their single writer —, import and export files, the start-up
// files, Plasma's colours for "auto" tokens, and what the running host reports.
//
// Every method returns plain values for JavaScript: "" or an error message for writes.
class SettingsBackend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString configDir READ configDir CONSTANT)
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QVariantMap plasmaTheme READ plasmaTheme NOTIFY plasmaChanged)
    Q_PROPERTY(qreal plasmaAnimationFactor READ plasmaAnimationFactor NOTIFY plasmaChanged)
    Q_PROPERTY(bool hostRunning READ hostRunning NOTIFY hostChanged)
    Q_PROPERTY(QStringList hostFeatures READ hostFeatures NOTIFY hostChanged)
    // What the running host's sources reported ("<source>: <message>").
    Q_PROPERTY(QStringList hostReports READ hostReports NOTIFY hostChanged)
    Q_PROPERTY(bool spectrumToolFound READ spectrumToolFound CONSTANT)

public:
    static constexpr qint64 kMaxFileBytes = 64 * 1024;

    // configDir/autostartDir/servicesDir/hostBinary: empty = the standard locations.
    explicit SettingsBackend(const QString &configDir = QString(), QObject *parent = nullptr);
    ~SettingsBackend() override;

    QString configDir() const { return m_dir; }
    QString version() const;
    QVariantMap plasmaTheme() const;
    qreal plasmaAnimationFactor() const;
    bool hostRunning() const { return m_hostRunning; }
    QStringList hostFeatures() const { return m_hostFeatures; }
    QStringList hostReports() const { return m_hostReports; }
    bool spectrumToolFound() const;

    // Paths of the start-up files (overridable for tests).
    void setStartupPaths(const QString &autostartDir, const QString &servicesDir, const QStringList &systemAutostartDirs,
                         const QString &hostBinary);

    // {settingsText: text or null, builtinTexts: [text], presetFiles: [{file, text} or {file, error}]}
    Q_INVOKABLE QVariantMap readAll() const;
    Q_INVOKABLE QString writeSettings(const QString &text);
    // file: a plain file name in presets/ ("<id>.json").
    Q_INVOKABLE QString writePreset(const QString &file, const QString &text);
    Q_INVOKABLE QString removePreset(const QString &file);
    // Local files chosen in a file dialog (file:// URLs or paths); 64 KiB limit for reading.
    Q_INVOKABLE QVariantMap readFile(const QString &url) const;
    Q_INVOKABLE QString writeFile(const QString &url, const QString &text);
    // {autostart, dbusActivation, autostartSystem, dbusSystem}: whether each start-up file is
    // in effect and whether a system-wide file exists (then it cannot be removed per user).
    Q_INVOKABLE QVariantMap startupState() const;
    Q_INVOKABLE QString setStartup(const QString &kind, bool enabled);
    // Asks the running host for its capabilities (asynchronous; hostChanged follows) and reads
    // the reports it keeps in its state directory.
    Q_INVOKABLE void refreshHost();

Q_SIGNALS:
    void configChanged();
    void plasmaChanged();
    void hostChanged();

private:
    QString writeText(const QString &path, const QString &text, bool privateFile);
    QString autostartPath() const;
    QString servicePath() const;
    QString autostartContent() const;
    QString serviceContent() const;
    void watch();

    QString m_dir;
    QString m_autostartDir;
    QString m_servicesDir;
    QStringList m_systemAutostartDirs;
    QString m_hostBinary;
    FileWatch *m_watch = nullptr;
    PlasmaGlobals *m_plasma = nullptr;
    bool m_hostRunning = false;
    QStringList m_hostFeatures;
    QStringList m_hostReports;
};

} // namespace Eyot
