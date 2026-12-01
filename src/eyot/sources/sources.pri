# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the built-in sources (docs/sources.md), included by
# src/eyot/eyot.pro. Shared helpers live here; each group of sources brings
# its own .pri when it has C++ code (QML types use QML_ELEMENT and join the
# Eyot.Host module).

INCLUDEPATH += $$PWD

HEADERS += $$PWD/wallclock.h
SOURCES += $$PWD/wallclock.cpp

exists($$PWD/media/media.pri): include($$PWD/media/media.pri)
exists($$PWD/system/system.pri): include($$PWD/system/system.pri)
exists($$PWD/activity/activity.pri): include($$PWD/activity/activity.pri)
exists($$PWD/devices/devices.pri): include($$PWD/devices/devices.pri)
exists($$PWD/extras/extras.pri): include($$PWD/extras/extras.pri)
