# SPDX-License-Identifier: GPL-3.0-or-later
#
# Test suites built and run by "make check" from the top-level project: the
# eyotctl unit tests, the API tests on a private bus (tests/api) and the media
# source's C++ tests (tests/media), the D-Bus name watch (tests/dbuswatch), the
# device sources' object-manager watch (tests/devices). The QML logic and view
# tests run without a build: tests/logic/run.sh.

TEMPLATE = subdirs
SUBDIRS = api media dbuswatch devices network panel
