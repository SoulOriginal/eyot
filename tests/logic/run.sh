#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Runs the QML tests headless with the Qt 6 qmltestrunner: the logic tests
# (tests/logic/tst_*.qml) and the view helper tests (tests/visual/tst_*.qml).
#   tests/logic/run.sh                 all tests
#   tests/logic/run.sh tst_queue.qml   one file (more qmltestrunner options may follow)
#   tests/logic/run.sh --lint          qmllint over qml/ and the tests first
# Files that import the host's C++ types (Eyot.Host: Main.qml, some sources)
# are linted with them by `make qmllint` in the host build, or here when
# EYOT_QML_IMPORTS names the build's qmlimports directory.
# Environment: QMAKE (default qmake6), QT_HOST_BINS (overrides the query),
# EYOT_QML_IMPORTS (see above).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)

bins=${QT_HOST_BINS:-}
if [ -z "$bins" ]; then
    qmake=${QMAKE:-qmake6}
    bins=$("$qmake" -query QT_HOST_BINS 2>/dev/null || true)
fi
# Distributions also install Qt 5 tools under the same names in /usr/bin: never guess from PATH.
if [ -z "$bins" ] || [ ! -x "$bins/qmltestrunner" ]; then
    echo "run.sh: Qt 6 qmltestrunner not found (set QT_HOST_BINS or QMAKE)" >&2
    exit 2
fi

lint=0
if [ "${1:-}" = "--lint" ]; then
    lint=1
    shift
fi

if [ "$lint" = 1 ]; then
    imports=${EYOT_QML_IMPORTS:-}
    if [ -n "$imports" ]; then
        # shellcheck disable=SC2046
        "$bins/qmllint" -I "$root/qml" -I "$imports" \
            $(find "$root/qml" "$here" "$root/tests/visual" -name '*.qml' -o -name '*.mjs' | sort)
    else
        # shellcheck disable=SC2046
        "$bins/qmllint" -I "$root/qml" \
            $(find "$root/qml" "$here" "$root/tests/visual" \( -name '*.qml' -o -name '*.mjs' \) \
                  -exec grep -L '^import Eyot\.Host' {} + | sort)
    fi
fi

# The preset files are read with XMLHttpRequest from the source tree.
run() {
    env QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 \
        "$bins/qmltestrunner" -platform offscreen -input "$@"
}

cd "$here"
if [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; then
    case "$1" in
        /*) input=$1 ;;
        *) input="$here/$1" ;;
    esac
    shift
    run "$input" "$@"
    exit
fi
status=0
run "$here" "$@" || status=$?
run "$root/tests/visual" "$@" || status=$?
exit $status
