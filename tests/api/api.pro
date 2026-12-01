# SPDX-License-Identifier: GPL-3.0-or-later
#
# The API test suites: unit tests of eyotctl, then the tests on a private bus.

TEMPLATE = subdirs
SUBDIRS = unit run
run.file = run.pro
run.depends = unit
