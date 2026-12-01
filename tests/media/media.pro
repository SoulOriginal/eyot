# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of the media source's C++ parts: the spectrum
# analyser bridge with a fake analyser script, and the remote cover-art cache
# (URL rules, cache files, downloads from a local test server). No bus, no
# window; `make check` runs them headless.

include(../../src/common/common.pri)

TEMPLATE = app
TARGET = tst_media
QT += core network concurrent qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs
INCLUDEPATH += ../../src/eyot/sources/media

HEADERS += \
    ../../src/eyot/sources/media/artcache.h \
    ../../src/eyot/sources/media/mediaspectrum.h
SOURCES += \
    tst_media.cpp \
    ../../src/eyot/sources/media/artcache.cpp \
    ../../src/eyot/sources/media/mediaspectrum.cpp
DEFINES += EYOT_MEDIA_TEST_DIR=\\\"$$PWD\\\"
OTHER_FILES += fake-cava
