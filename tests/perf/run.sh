#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Performance measurements of the Eyot host.
#
#   tests/perf/run.sh [BUILD_DIR] [options of "perf.py run"]
#
# BUILD_DIR is the qmake build directory (default: ./build); the host under
# test is BUILD_DIR/src/eyot/eyot. By default everything runs in a session of
# its own: a private D-Bus daemon (tests/dbus/session.conf, no activation) and
# a headless KWin (kwin_wayland --virtual), so nothing shows on the screen.
# Examples:
#   tests/perf/run.sh build --label baseline
#   tests/perf/run.sh build --quick --only idle,transitions --presets glass
#   python3 tests/perf/perf.py compare perf-results/perf-a.json perf-results/perf-b.json
# Results: perf-results/perf-<label>.json and .md. Exit status 1 when a
# criterion fails.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
build=build
case ${1:-} in
"" | -*) ;;
*) build=$1; shift ;;
esac
host=$build/src/eyot/eyot
if [ ! -x "$host" ]; then
    echo "perf: no host binary at $host (build first: qmake6 && make)" >&2
    exit 2
fi
exec python3 -I "$here/perf.py" run --host "$host" "$@"
