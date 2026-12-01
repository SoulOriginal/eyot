// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QQmlParserStatus>
#include <QString>
#include <QtQml/qqmlregistration.h>

namespace Eyot {

class FileWatch;

// Plasma's own OSD switch for the OSD "replace" mode.
//
//   PlasmaOsdSwitch {
//       replace: mode === "replace"       // wanted
//       onUserReenabled: ...              // the user turned Plasma's pop-ups back on
//   }
//
// While `replace` is true the switch holds Plasma's OSD off: it first records the previous
// state of plasmarc [OSD] Enabled (including "the key was absent") in the state directory
// (osd-restore.json, the format of OsdRestore), then writes Enabled=false through KConfig with
// change notification. It puts the recorded value back when `replace` becomes false, when the
// application quits and when the object is destroyed; an absent key is deleted, not set.
//
// Crash recovery: on start-up a record left behind is restored unless `replace` is true, in
// which case the switch simply stays engaged.
//
// Never fight the user: while engaged it watches plasmarc (inotify, no polling). If Enabled
// becomes anything but false, it drops its record without writing and emits userReenabled();
// the caller is expected to fall back to mirror mode.
class PlasmaOsdSwitch : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    QML_ELEMENT

    Q_PROPERTY(bool replace READ replace WRITE setReplace NOTIFY replaceChanged)
    Q_PROPERTY(bool engaged READ engaged NOTIFY engagedChanged)
    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    explicit PlasmaOsdSwitch(QObject *parent = nullptr);
    ~PlasmaOsdSwitch() override;

    bool replace() const { return m_replace; }
    void setReplace(bool replace);
    bool engaged() const { return m_engaged; }
    // Built with KConfig (the switch can do nothing without it).
    bool available() const;
    QString error() const { return m_error; }

    // The current value of plasmarc [OSD] Enabled as Plasma reads it (absent = true).
    Q_INVOKABLE bool nativeEnabled() const;

    void classBegin() override;
    void componentComplete() override;

    // Paths, for tests.
    static QString configPath();

Q_SIGNALS:
    void replaceChanged();
    void engagedChanged();
    void errorChanged();
    void userReenabled();

private:
    void apply();
    bool engage();
    void release();
    void onConfigChanged();
    void setEngaged(bool engaged);
    void setError(const QString &error);

    bool m_replace = false;
    bool m_engaged = false;
    bool m_complete = false;
    QString m_error;
    FileWatch *m_watch = nullptr;
};

} // namespace Eyot
