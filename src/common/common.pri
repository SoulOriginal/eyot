# SPDX-License-Identifier: GPL-3.0-or-later
#
# Build settings shared by every Eyot C++ project: the public names from
# config.pri, the language level and the warning policy.
#
#   CONFIG+=eyot_werror   treat compiler warnings as errors

include($$PWD/../../config.pri)

CONFIG += c++17 warn_on
CONFIG -= debug_and_release debug_and_release_target

# Names config.pri defines as variables only (binary names; the host binary
# name is also the layer-shell scope).
DEFINES += \
    EYOT_HOST_BINARY=\\\"$$EYOT_HOST_BINARY\\\" \
    EYOT_CTL_BINARY=\\\"$$EYOT_CTL_BINARY\\\"

# Per-user prefix by default; packagers pass PREFIX=/usr.
isEmpty(PREFIX): PREFIX = $$(HOME)/.local
# "PREFIX=~/.local" is not expanded by every shell (zsh keeps "~" after "=").
PREFIX = $$replace(PREFIX, ^~/, $$(HOME)/)
PREFIX = $$clean_path($$PREFIX)

DEFINES += \
    QT_NO_KEYWORDS \
    QT_NO_URL_CAST_FROM_STRING \
    QT_NO_NARROWING_CONVERSIONS_IN_CONNECT \
    QT_NO_FOREACH

# warn_on gives -Wall -Wextra.
eyot_werror: QMAKE_CXXFLAGS_WARN_ON += -Werror

# Drop optional libraries that end up unused.
QMAKE_LFLAGS += -Wl,--as-needed

# Common helpers (paths, names) available to every project.
INCLUDEPATH += $$PWD

# An include directory as a system directory, so that warnings inside
# third-party headers are not reported as ours. The compiler's own default
# directories are never repeated: "-isystem /usr/include" would break the C++
# standard library headers.
defineReplace(eyotSystemInclude) {
    dir = $$clean_path($$1)
    equals(dir, /usr/include)|equals(dir, /usr/local/include): return()
    # One word, so that $$unique() keeps flag and directory together.
    return(-isystem$$dir)
}

# Qt's headers as system headers. qmake passes them with -I, and newer
# compilers warn inside them (GCC 16 -Wsfinae-incomplete with Qt 6.11); a
# directory given with both -I and -isystem is searched as a system one.
# Call it once QT is final:  QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
defineReplace(eyotQtSystemIncludes) {
    flags =
    for(module, QT) {
        for(dir, QT.$${module}.includes): flags += $$eyotSystemInclude($$dir)
    }
    return($$unique(flags))
}
