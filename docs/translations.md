# Translations

Eyot speaks the user's language where a translation exists; English needs none.

## How it works

- Island and settings window (Qt). User-visible text in QML and in the `.mjs` modules is
  wrapped in `qsTr()` (C++: `tr()`). The translation context is the file's base name
  (`battery.mjs` → `battery`, `BatteryCore.qml` → `BatteryCore`); in `.mjs` modules `qsTr` works
  the same as in QML. Where a number decides the word form, use numerus:
  `qsTr("%n items", "", n)` (Russian has three forms). Texts that only exist as data (built-in
  preset names) are listed with `QT_TRANSLATE_NOOP` and looked up with `qsTranslate`.
  Without a translation `qsTr` returns the English source, so tests compare English.
- `translations/eyot_<lang>.ts` are compiled by `lrelease` at build time
  (`src/common/translations.pri`) and embedded as `:/i18n/eyot_<lang>.qm`; both `eyot` and
  `eyot-settings` install the one for the user's languages (`LANGUAGE`, `LC_MESSAGES`, `LANG`).
- Panel widget (gettext). `plasmoid/` uses Plasma's `i18n()`. Its messages live in
  `translations/plasmoid/<lang>.po`; the compiled
  `plasmoid/contents/locale/<lang>/LC_MESSAGES/plasma_applet_io.github.eyotisland.panel.mo` is
  committed, because the widget is installed straight from `plasmoid/`. Its name and description
  are translated in `plasmoid/metadata.json` (`"Name[ru]"`).

Do not translate identifiers, D-Bus names, setting keys, icon names or text that comes from
other programs (device names, track titles, Plasma's own pop-up text).

## Updating after code changes

```sh
tools/update-translations.sh            # lupdate, xgettext/msgmerge, msgfmt
```

Then translate the new messages (Qt Linguist for `.ts`, any `.po` editor for `.po`) and run it
again to recompile the `.mo`.

## Adding a language

```sh
tools/update-translations.sh --new de
```

This creates `translations/eyot_de.ts` and `translations/plasmoid/de.po`; translate both and run
the script once more. The build picks up every `eyot_*.ts` by itself.

## Checking

```sh
tools/update-translations.sh --check
```

Changes nothing and exits 1 when a `.ts` or `.po` is behind the code, a message is unfinished,
empty, fuzzy or fails `lrelease -fail-on-invalid`, or a committed `.mo` differs from its `.po`
(compared by content: git does not keep file times). `tests/logic/tst_translations.qml` checks
the shipped files in the usual test run: every message translated, the language's number of
plural forms, placeholders and `·` separators kept.
