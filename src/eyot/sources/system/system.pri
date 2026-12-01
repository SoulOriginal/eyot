# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the system sources: Plasma's OSD switch for the
# replace mode and the audio volume watch (PulseAudioQt, optional).

INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/audiovolumewatch.h \
    $$PWD/plasmaosdswitch.h

SOURCES += \
    $$PWD/audiovolumewatch.cpp \
    $$PWD/plasmaosdswitch.cpp
