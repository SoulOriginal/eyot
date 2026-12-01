#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Refreshes the translation sources from the code (docs/translations.md):
#   translations/eyot_<lang>.ts      Qt Linguist files of the island and the settings window
#                                    (qsTr in qml/ and src/eyot/); lrelease compiles them at build time
#   translations/plasmoid/<lang>.po  gettext files of the panel widget (i18n in plasmoid/)
#   plasmoid/contents/locale/<lang>/LC_MESSAGES/plasma_applet_<id>.mo   compiled here, committed:
#                                    the widget is installed straight from plasmoid/
#   tools/update-translations.sh            update every language
#   tools/update-translations.sh --new de   start a language
#   tools/update-translations.sh --check    change nothing; exit 1 when a translation is not
#                                           complete: a message unfinished, empty or failing
#                                           lrelease's checks, a .po entry untranslated or fuzzy,
#                                           a file behind the code, or a .mo that differs from
#                                           its .po
# Environment: QMAKE (default qmake6) or QT_HOST_BINS for lupdate and lrelease.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
cd "$root"

bins=${QT_HOST_BINS:-}
[ -n "$bins" ] || bins=$("${QMAKE:-qmake6}" -query QT_HOST_BINS 2>/dev/null || true)
for t in lupdate lrelease; do
    [ -x "$bins/$t" ] || { echo "update-translations.sh: Qt 6 $t not found (set QT_HOST_BINS)" >&2; exit 2; }
done
for t in xgettext msgmerge msgfmt msginit msgunfmt; do
    command -v "$t" >/dev/null 2>&1 || { echo "update-translations.sh: $t (gettext) not found" >&2; exit 2; }
done

mode=update
case "${1:-}" in
    --check) mode=check ;;
    --new)
        lang=${2:?language code, e.g. de}
        [ -e "translations/eyot_$lang.ts" ] || printf '<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n<TS version="2.1" language="%s"></TS>\n' "$lang" >"translations/eyot_$lang.ts"
        [ -e "translations/plasmoid/$lang.po" ] || touch "translations/plasmoid/$lang.po.new"
        ;;
    "") ;;
    *) echo "usage: tools/update-translations.sh [--new LANG | --check]" >&2; exit 2 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

lupdate_into() {
    "$bins/lupdate" -silent -extensions qml,mjs,js,cpp,h -locations none -no-obsolete qml src/eyot -ts "$1"
}

# The widget's messages; no creation date, so that an update without changes changes nothing.
id=$(sed -n 's/^[[:space:]]*"Id":[[:space:]]*"\([^"]*\)".*/\1/p' plasmoid/metadata.json | head -n 1)
domain=plasma_applet_$id
pot=$tmp/$domain.pot
find plasmoid -name '*.qml' | LC_ALL=C sort | xargs xgettext --from-code=UTF-8 -L JavaScript --kde \
    -ki18n:1 -ki18nc:1c,2 -ki18np:1,2 -ki18ncp:1c,2,3 --package-name="$id" -o "$pot.in"
sed '/^"POT-Creation-Date:/d' "$pot.in" >"$pot"

if [ "$mode" = check ]; then
    failed=0
    fail() { echo "update-translations.sh: $*" >&2; failed=1; }
    for ts in translations/eyot_*.ts; do
        [ -e "$ts" ] || continue
        cp "$ts" "$tmp/current.ts"
        lupdate_into "$tmp/current.ts"
        cmp -s "$ts" "$tmp/current.ts" || fail "$ts is behind the code: run tools/update-translations.sh"
        grep -q 'type="unfinished"' "$tmp/current.ts" && fail "$ts: unfinished messages"
        grep -qE '<translation>[[:space:]]*</translation>|<numerusform>[[:space:]]*</numerusform>|<translation */>' \
            "$tmp/current.ts" && fail "$ts: empty translations"
        "$bins/lrelease" -silent -fail-on-unfinished -fail-on-invalid "$tmp/current.ts" -qm "$tmp/current.qm" \
            || fail "$ts: lrelease reports problems (above)"
    done
    for po in translations/plasmoid/*.po; do
        [ -e "$po" ] || continue
        lang=$(basename "$po" .po)
        cp "$po" "$tmp/current.po"
        msgmerge --quiet --update --backup=none --no-fuzzy-matching --no-location "$tmp/current.po" "$pot"
        cmp -s "$po" "$tmp/current.po" || fail "$po is behind the code: run tools/update-translations.sh"
        stats=$(LC_ALL=C msgfmt --check --statistics -o "$tmp/current.mo" "$tmp/current.po" 2>&1) \
            || fail "$po: msgfmt reports problems: $stats"
        case "$stats" in
            *fuzzy*|*untranslated*) fail "$po: $stats" ;;
        esac
        mo=plasmoid/contents/locale/$lang/LC_MESSAGES/$domain.mo
        if [ ! -e "$mo" ]; then
            fail "$mo is missing: run tools/update-translations.sh"
        else
            msgfmt -o "$tmp/po.mo" "$po"
            msgunfmt "$tmp/po.mo" >"$tmp/po.txt"
            msgunfmt "$mo" >"$tmp/mo.txt"
            cmp -s "$tmp/po.txt" "$tmp/mo.txt" || fail "$mo differs from $po: run tools/update-translations.sh"
        fi
    done
    [ "$failed" = 0 ] && echo "update-translations.sh: translations complete"
    exit "$failed"
fi

# Qt: the island (qml/, src/eyot/) and the settings window (qml/settings, src/eyot/settings).
for ts in translations/eyot_*.ts; do
    [ -e "$ts" ] || continue
    lupdate_into "$ts"
done

# gettext: the panel widget.
for new in translations/plasmoid/*.po.new; do
    [ -e "$new" ] || continue
    lang=$(basename "$new" .po.new)
    msginit --no-translator --no-wrap -l "$lang.UTF-8" -i "$pot" -o "translations/plasmoid/$lang.po"
    rm -f "$new"
done
for po in translations/plasmoid/*.po; do
    [ -e "$po" ] || continue
    lang=$(basename "$po" .po)
    msgmerge --quiet --update --backup=none --no-fuzzy-matching --no-location "$po" "$pot"
    mkdir -p "plasmoid/contents/locale/$lang/LC_MESSAGES"
    msgfmt --check -o "plasmoid/contents/locale/$lang/LC_MESSAGES/$domain.mo" "$po"
done
echo "update-translations.sh: done"
