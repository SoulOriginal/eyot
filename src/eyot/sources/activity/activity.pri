# SPDX-License-Identifier: GPL-3.0-or-later
#
# C++ parts of the activity sources: the PipeWire capture
# monitor (optional libpipewire, EYOT_HAVE_PIPEWIRE from deps.pri), the
# notification watcher, desktop entries, bus peers and the event sound
# (optional libcanberra: CONFIG+=eyot_no_canberra turns it off).

isEmpty(CANBERRA_INCDIR): CANBERRA_INCDIR = $$DEP_INCDIR
!eyot_no_canberra:exists($$CANBERRA_INCDIR/canberra.h) {
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$CANBERRA_INCDIR)
    LIBS += -L$$DEP_LIBDIR -lcanberra
    DEFINES += EYOT_HAVE_CANBERRA
    !build_pass: message("Eyot activity sources: event sounds through libcanberra")
}

INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/activityhelpers.h \
    $$PWD/notificationwatcher.h \
    $$PWD/pipewiremonitor.h

SOURCES += \
    $$PWD/activityhelpers.cpp \
    $$PWD/notificationwatcher.cpp \
    $$PWD/pipewiremonitor.cpp
