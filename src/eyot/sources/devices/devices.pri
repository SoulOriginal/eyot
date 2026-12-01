# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the device sources: a watch of D-Bus object
# managers (BlueZ, UDisks2) with arg0-filtered property changes, the default
# sound output (PulseAudioQt, optional: EYOT_HAVE_PULSEAUDIOQT from deps.pri)
# and the list of screens.

INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/audiooutputwatch.h \
    $$PWD/objectmanagerwatch.h \
    $$PWD/screenwatch.h

SOURCES += \
    $$PWD/audiooutputwatch.cpp \
    $$PWD/objectmanagerwatch.cpp \
    $$PWD/screenwatch.cpp
