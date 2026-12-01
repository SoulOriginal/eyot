# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the media source (qml/sources/media): the bridge to
# the optional spectrum analyser (a runtime tool, nothing at build time) and
# the remote cover-art cache (Qt Network, part of Qt's base modules). Both are
# QML types of Eyot.Host.

QT += network
INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/artcache.h \
    $$PWD/mediaspectrum.h

SOURCES += \
    $$PWD/artcache.cpp \
    $$PWD/mediaspectrum.cpp
