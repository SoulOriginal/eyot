#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Packs the panel widget (plasmoid/) into a .plasmoid file for the KDE Store:
# a zip archive with metadata.json at its root. Before packing it checks that the widget's
# version and the island's public names match config.pri.
#
# Usage: tools/build-plasmoid.sh [OUTPUT_DIR]     (default: build/)
# Needs one of: bsdtar, zip, python3.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
src=$root/plasmoid
out=${1:-$root/build}

die() { printf 'build-plasmoid.sh: %s\n' "$*" >&2; exit 1; }

value() {
    sed -n "s/^$1[[:space:]]*=[[:space:]]*//p" "$root/config.pri" | head -n 1
}

version=$(value EYOT_VERSION)
bus=$(value EYOT_DBUS_NAME)
path=$(value EYOT_DBUS_PATH)
iface=$(value EYOT_DBUS_INTERFACE)
[ -n "$version" ] && [ -n "$bus" ] && [ -n "$path" ] && [ -n "$iface" ] || die "config.pri: names not found"

id=$(sed -n 's/^[[:space:]]*"Id":[[:space:]]*"\([^"]*\)".*/\1/p' "$src/metadata.json" | head -n 1)
pversion=$(sed -n 's/^[[:space:]]*"Version":[[:space:]]*"\([^"]*\)".*/\1/p' "$src/metadata.json" | head -n 1)
[ -n "$id" ] || die "plasmoid/metadata.json: no Id"
[ "$pversion" = "$version" ] || die "plasmoid/metadata.json: Version $pversion, config.pri: $version"

main=$src/contents/ui/main.qml
grep -q "busName: \"$bus\"" "$main" || die "main.qml: bus name differs from config.pri ($bus)"
grep -q "panelPath: \"$path/Panel\"" "$main" || die "main.qml: object path differs from config.pri ($path/Panel)"
grep -q "panelInterface: \"$iface.Panel\"" "$main" || die "main.qml: interface differs from config.pri ($iface.Panel)"

mkdir -p "$out"
file=$(cd "$out" && pwd)/$id-$version.plasmoid
rm -f "$file"
cd "$src"
# fixed order and no build leftovers: only metadata.json and contents/
files=$(find metadata.json contents -type f ! -name '*~' | LC_ALL=C sort)
if command -v bsdtar >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    bsdtar --format zip -cf "$file" $files
elif command -v zip >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    zip -q -X "$file" $files
elif command -v python3 >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z:
    for f in sys.argv[2:]:
        z.write(f)' "$file" $files
else
    die "need bsdtar, zip or python3 to write the archive"
fi
printf '%s\n' "$file"
