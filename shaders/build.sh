#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Regenerates the committed shader packages. Run it with the qsb of the OLDEST
# supported Qt (6.11): newer Qt versions read older packages, not the other way round.
# Writes <name>.frag.qsb and records the source hash in <name>.frag.sha256, which
# check.sh compares to catch a package that was not regenerated after a source change.
set -eu
cd "$(dirname "$0")"
QSB=${QSB:-$(qmake6 -query QT_HOST_BINS 2>/dev/null)/qsb}
[ -x "$QSB" ] || QSB=qsb
for src in *.frag; do
    "$QSB" --glsl "100es,120,150" --hlsl 50 --msl 12 -o "$src.qsb" "$src"
    sha256sum "$src" | cut -d' ' -f1 > "$src.sha256"
    echo "$src.qsb ($("$QSB" --version 2>/dev/null | head -n 1))"
done
