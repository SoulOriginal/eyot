# SPDX-License-Identifier: GPL-3.0-or-later
#
# Install locations. The default is the per-user prefix
# ~/.local; packagers pass PREFIX=/usr. Every variable can be overridden on
# the qmake command line, for example:
#
#   qmake6 PREFIX=/usr
#   qmake6 PREFIX=~/.local AUTOSTART_DIR=/somewhere/else
#
# Include this file from every project that installs something.

isEmpty(PREFIX): PREFIX = $$(HOME)/.local
# "PREFIX=~/.local" is not expanded by every shell.
PREFIX = $$replace(PREFIX, ^~/, $$(HOME)/)
PREFIX = $$clean_path($$PREFIX)

isEmpty(BINDIR):            BINDIR = $$PREFIX/bin
isEmpty(DATADIR):           DATADIR = $$PREFIX/share
isEmpty(DBUS_SERVICES_DIR): DBUS_SERVICES_DIR = $$DATADIR/dbus-1/services
isEmpty(APPLICATIONS_DIR):  APPLICATIONS_DIR = $$DATADIR/applications
isEmpty(ICONS_DIR):         ICONS_DIR = $$DATADIR/icons/hicolor

# Per-user prefix: the user's XDG config directory; system prefixes: the
# system XDG directories.
EYOT_USER_CONFIG_HOME = $$(XDG_CONFIG_HOME)
isEmpty(EYOT_USER_CONFIG_HOME): EYOT_USER_CONFIG_HOME = $$(HOME)/.config

equals(PREFIX, $$clean_path($$(HOME)/.local)) {
    EYOT_PER_USER = 1
    isEmpty(AUTOSTART_DIR):    AUTOSTART_DIR = $$EYOT_USER_CONFIG_HOME/autostart
    isEmpty(SYSTEMD_USER_DIR): SYSTEMD_USER_DIR = $$EYOT_USER_CONFIG_HOME/systemd/user
} else: equals(PREFIX, /usr) {
    EYOT_PER_USER = 0
    isEmpty(AUTOSTART_DIR):    AUTOSTART_DIR = /etc/xdg/autostart
    isEmpty(SYSTEMD_USER_DIR): SYSTEMD_USER_DIR = /usr/lib/systemd/user
} else {
    EYOT_PER_USER = 0
    isEmpty(AUTOSTART_DIR):    AUTOSTART_DIR = $$PREFIX/etc/xdg/autostart
    isEmpty(SYSTEMD_USER_DIR): SYSTEMD_USER_DIR = $$PREFIX/lib/systemd/user
}
