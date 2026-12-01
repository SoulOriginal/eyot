// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QCoreApplication>
#include <QLocale>
#include <QTranslator>

namespace Eyot {

// Installs the translation of the user's interface languages (LANGUAGE, LC_MESSAGES, LANG) from
// the embedded :/i18n/eyot_<lang>.qm (src/common/translations.pri). English needs none. Call it
// after the application object exists and before QML is loaded.
inline void installTranslations()
{
    auto *translator = new QTranslator(QCoreApplication::instance());
    if (translator->load(QLocale(), QStringLiteral("eyot"), QStringLiteral("_"), QStringLiteral(":/i18n")))
        QCoreApplication::installTranslator(translator);
    else
        delete translator;
}

} // namespace Eyot
