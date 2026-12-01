// SPDX-License-Identifier: GPL-3.0-or-later
#include "plasmaglobals.h"

#include "filewatch.h"

#include <QStandardPaths>
#include <QStringList>
#include <QtConcurrent/QtConcurrentRun>

#include <algorithm>
#include <cmath>

#ifdef EYOT_HAVE_KCONFIG
#include <KConfig>
#include <KConfigGroup>
#endif

namespace Eyot {

namespace {

constexpr int kDebounceMs = 100;

#ifdef EYOT_HAVE_KCONFIG
// KConfig stores colours as "r,g,b" or "r,g,b,a" (decimal) or "#rrggbb".
QString colorString(const KConfigGroup &group, const char *key)
{
    const QString raw = group.readEntry(key, QString()).trimmed();
    if (raw.isEmpty())
        return {};
    if (raw.startsWith(QLatin1Char('#')))
        return raw.toLower();
    const QStringList parts = raw.split(QLatin1Char(','));
    if (parts.size() != 3 && parts.size() != 4)
        return {};
    int v[4] = {0, 0, 0, 255};
    for (qsizetype i = 0; i < parts.size(); ++i) {
        bool ok = false;
        v[i] = parts.at(i).trimmed().toInt(&ok);
        if (!ok || v[i] < 0 || v[i] > 255)
            return {};
    }
    if (parts.size() == 4)
        return QStringLiteral("#%1%2%3%4")
            .arg(v[3], 2, 16, QLatin1Char('0'))
            .arg(v[0], 2, 16, QLatin1Char('0'))
            .arg(v[1], 2, 16, QLatin1Char('0'))
            .arg(v[2], 2, 16, QLatin1Char('0'));
    return QStringLiteral("#%1%2%3")
        .arg(v[0], 2, 16, QLatin1Char('0'))
        .arg(v[1], 2, 16, QLatin1Char('0'))
        .arg(v[2], 2, 16, QLatin1Char('0'));
}

QVariantMap colorGroup(const KConfig &config, const char *group, std::initializer_list<const char *> keys)
{
    QVariantMap out;
    const KConfigGroup g = config.group(QString::fromLatin1(group));
    for (const char *key : keys) {
        const QString c = colorString(g, key);
        if (!c.isEmpty())
            out.insert(QString::fromLatin1(key), c);
    }
    return out;
}
#endif

} // namespace

PlasmaGlobals::PlasmaGlobals(QObject *parent)
    : QObject(parent)
    , m_watch(new FileWatch(kDebounceMs, this))
{
    m_watch->setFiles({kdeglobalsPath()});
    connect(m_watch, &FileWatch::changed, this, &PlasmaGlobals::reloadAsync);
    connect(&m_future, &QFutureWatcher<Values>::finished, this, [this] {
        apply(m_future.result());
        if (m_reloadPending) {
            m_reloadPending = false;
            reloadAsync();
        }
    });
}

PlasmaGlobals::~PlasmaGlobals()
{
    m_future.waitForFinished();
}

QString PlasmaGlobals::kdeglobalsPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/kdeglobals");
}

PlasmaGlobals::Values PlasmaGlobals::read()
{
    Values v;
#ifdef EYOT_HAVE_KCONFIG
    // A fresh instance per read: KConfig objects are not shared across threads.
    const KConfig config(QStringLiteral("kdeglobals"), KConfig::CascadeConfig);

    const double factor = config.group(QStringLiteral("KDE")).readEntry("AnimationDurationFactor", 1.0);
    // A missing key means 1.0; nonsense values are clamped.
    v.animationFactor = std::isfinite(factor) ? std::clamp(factor, 0.0, 20.0) : 1.0;

    QVariantMap colors;
    colors.insert(QStringLiteral("Header"),
                  colorGroup(config, "Colors:Header", {"BackgroundNormal", "ForegroundNormal"}));
    colors.insert(QStringLiteral("Window"),
                  colorGroup(config, "Colors:Window",
                             {"BackgroundNormal", "ForegroundNormal", "ForegroundInactive", "ForegroundPositive",
                              "ForegroundNegative", "ForegroundNeutral"}));
    colors.insert(QStringLiteral("Selection"), colorGroup(config, "Colors:Selection", {"BackgroundNormal"}));

    const KConfigGroup general = config.group(QStringLiteral("General"));
    QVariantMap font;
    const QString fontSpec = general.readEntry("font", QString());
    if (!fontSpec.isEmpty()) {
        const QStringList parts = fontSpec.split(QLatin1Char(','));
        font.insert(QStringLiteral("family"), parts.value(0).trimmed());
        bool ok = false;
        const double size = parts.value(1).toDouble(&ok);
        if (ok && size > 0)
            font.insert(QStringLiteral("pointSize"), size);
    }

    v.theme.insert(QStringLiteral("colors"), colors);
    v.theme.insert(QStringLiteral("accentColor"), colorString(general, "AccentColor"));
    v.theme.insert(QStringLiteral("font"), font);
    v.theme.insert(QStringLiteral("colorScheme"), general.readEntry("ColorScheme", QString()));
#endif
    return v;
}

QString PlasmaGlobals::iconTheme()
{
#ifdef EYOT_HAVE_KCONFIG
    const KConfig config(QStringLiteral("kdeglobals"), KConfig::CascadeConfig);
    return config.group(QStringLiteral("Icons")).readEntry("Theme", QStringLiteral("breeze"));
#else
    return {};
#endif
}

void PlasmaGlobals::loadNow()
{
    apply(read());
}

void PlasmaGlobals::reloadAsync()
{
    if (m_future.isRunning()) {
        m_reloadPending = true;
        return;
    }
    m_future.setFuture(QtConcurrent::run(&PlasmaGlobals::read));
}

void PlasmaGlobals::apply(const Values &v)
{
    const bool factorChanged = v.animationFactor != m_values.animationFactor;
    const bool themeDiffers = v.theme != m_values.theme;
    m_values = v;
    if (factorChanged)
        Q_EMIT animationFactorChanged();
    if (themeDiffers)
        Q_EMIT themeChanged();
}

} // namespace Eyot
