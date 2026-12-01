#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Fails when a shader source changed after its package was built.
set -eu
cd "$(dirname "$0")"
rc=0
for src in *.frag; do
    if [ ! -f "$src.qsb" ] || [ ! -f "$src.sha256" ]; then
        echo "missing package for $src (run shaders/build.sh with Qt 6.11)"; rc=1; continue
    fi
    if [ "$(sha256sum "$src" | cut -d' ' -f1)" != "$(cat "$src.sha256")" ]; then
        echo "$src changed since $src.qsb was built (run shaders/build.sh with Qt 6.11)"; rc=1
    fi
done
[ $rc = 0 ] && echo "shaders: packages up to date"
exit $rc
