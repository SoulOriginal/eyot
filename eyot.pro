# SPDX-License-Identifier: GPL-3.0-or-later
#
# Eyot top-level project.
#
#   qmake6 PREFIX=~/.local && make && make install
#   make check          lint, unit, logic and API tests
#
# Shadow builds work as usual (mkdir build && cd build && qmake6 ..).
# Dependency paths and feature switches: src/common/deps.pri.

TEMPLATE = subdirs

SUBDIRS += eyot eyot_autotests
eyot.subdir = src/eyot
eyot_autotests.subdir = src/eyot/autotests
exists($$PWD/src/eyot/sources/system/autotests/autotests.pro) {
    SUBDIRS += eyot_osdswitch
    eyot_osdswitch.subdir = src/eyot/sources/system/autotests
}
exists($$PWD/src/eyot/sources/extras/autotests/autotests.pro) {
    SUBDIRS += eyot_extras
    eyot_extras.subdir = src/eyot/sources/extras/autotests
}

# Projects of other parts of the tree join automatically once they exist.
exists($$PWD/src/eyot/settings/settings.pro) {
    SUBDIRS += eyot_settings
    eyot_settings.subdir = src/eyot/settings
}
exists($$PWD/src/eyotctl/eyotctl.pro) {
    SUBDIRS += eyotctl
    eyotctl.subdir = src/eyotctl
}
exists($$PWD/tests/tests.pro) {
    SUBDIRS += tests
    tests.depends = eyot
    exists($$PWD/src/eyotctl/eyotctl.pro): tests.depends += eyotctl
}
exists($$PWD/packaging/packaging.pro) {
    SUBDIRS += packaging
    packaging.depends = eyot
}

OTHER_FILES += \
    config.pri \
    dbus/io.github.eyotisland.Eyot1.xml \
    README.md
