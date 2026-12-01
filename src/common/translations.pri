# SPDX-License-Identifier: GPL-3.0-or-later
# Translations of the island and the settings window (docs/translations.md): every
# translations/eyot_<lang>.ts is compiled by lrelease at build time and embedded at
# :/i18n/eyot_<lang>.qm, where installTranslations() (src/common/translations.h) finds it.
TRANSLATIONS += $$files($$clean_path($$PWD/../../translations)/eyot_*.ts)
CONFIG += lrelease embed_translations
QM_FILES_RESOURCE_PREFIX = /i18n
INCLUDEPATH += $$PWD
HEADERS += $$PWD/translations.h
