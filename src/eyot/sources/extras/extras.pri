# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the extras sources: the notification tap
# for KDE Connect's call notification, checks on received files (and the
# Plasma Vault service name) and the health probe (free disk space and
# temperatures).

INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/healthprobe.h \
    $$PWD/localfiles.h \
    $$PWD/notificationtap.h

SOURCES += \
    $$PWD/healthprobe.cpp \
    $$PWD/localfiles.cpp \
    $$PWD/notificationtap.cpp
