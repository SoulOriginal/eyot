# SPDX-License-Identifier: GPL-3.0-or-later
#
# "make check" runs the API tests on a private bus against the host and the
# eyotctl of this build tree (run.sh; see the comment at its top).

TEMPLATE = aux

check.commands = $$PWD/run.sh --eyotctl $$OUT_PWD/../../src/eyotctl/eyotctl $$OUT_PWD/../../src/eyot/eyot
QMAKE_EXTRA_TARGETS += check
