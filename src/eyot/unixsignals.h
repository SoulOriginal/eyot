// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>

class QSocketNotifier;

namespace Eyot {

// Turns SIGTERM, SIGINT and SIGHUP into a Qt signal through a self-pipe, so
// that the host can shut down cleanly: restore what it changed,
// release its bus name, exit.
class UnixSignals : public QObject
{
    Q_OBJECT
public:
    explicit UnixSignals(QObject *parent = nullptr);
    ~UnixSignals() override;

    bool isValid() const { return m_notifier != nullptr; }

Q_SIGNALS:
    void terminationRequested(int signal);

private:
    static void handler(int signal);
    void readPipe();

    QSocketNotifier *m_notifier = nullptr;
};

} // namespace Eyot
