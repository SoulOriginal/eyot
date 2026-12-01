// SPDX-License-Identifier: GPL-3.0-or-later
#include "islandsurface.h"

#include "host.h"
#include "shaperegion.h"

#include <QGuiApplication>
#include <QPlatformSurfaceEvent>

#ifdef EYOT_HAVE_LAYERSHELLQT
#include <LayerShellQt/Window>
#endif
#ifdef EYOT_HAVE_KWINDOWSYSTEM
#include <KWindowEffects>
#endif

namespace Eyot {

IslandSurface::IslandSurface(QWindow *parent)
    : QQuickWindow(parent)
{
    m_wayland = QGuiApplication::platformName().startsWith(QLatin1String("wayland"));

    setTitle(QStringLiteral("Eyot"));
    setColor(Qt::transparent);
    setFlags(flags() | Qt::FramelessWindowHint);
    resize(m_requestedSize);

    // "Accept nothing" until QML provides shapes: an empty mask would make
    // the whole transparent surface swallow clicks.
    m_inputRegion = acceptNothingRegion();
    QWindow::setMask(m_inputRegion);

#ifdef EYOT_HAVE_LAYERSHELLQT
    if (m_wayland) {
        // Everything that is part of the surface role is fixed before the
        // first show.
        m_layerShell = LayerShellQt::Window::get(this);
        if (m_layerShell) {
            m_layerShell->setLayer(LayerShellQt::Window::LayerOverlay);
            m_layerShell->setAnchors(LayerShellQt::Window::AnchorTop);
            m_layerShell->setExclusiveZone(0);
            m_layerShell->setMargins(QMargins());
            m_layerShell->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);
            m_layerShell->setActivateOnShow(false);
            m_layerShell->setScope(QStringLiteral(EYOT_HOST_BINARY));
        }
    }
#endif

    connect(this, &QQuickWindow::frameSwapped, this, [this] { m_frames.fetchAndAddRelaxed(1); }, Qt::DirectConnection);
    connect(this, &QWindow::screenChanged, this, [this](QScreen *s) {
        watchScreen(s);
        m_needsReapply = true;
        if (isExposed())
            reapply();
        Q_EMIT screenGeometryChanged();
    });
    watchScreen(screen());

    if (Host *host = Host::instance())
        host->registerSurface(this);
}

IslandSurface::~IslandSurface()
{
    if (Host *host = Host::instance())
        host->unregisterSurface(this);
}

void IslandSurface::classBegin()
{
}

void IslandSurface::componentComplete()
{
    m_complete = true;
    applySizeIfAllowed();
    show();
}

QScreen *IslandSurface::targetScreen() const
{
    return m_screen;
}

void IslandSurface::setTargetScreen(QScreen *s)
{
    if (m_screen == s)
        return;
    m_screen = s;
    if (s)
        setScreen(s);
#ifdef EYOT_HAVE_LAYERSHELLQT
    if (m_layerShell && !m_followActive)
        m_layerShell->setScreen(s);
#endif
    Q_EMIT targetScreenChanged();
    Q_EMIT screenGeometryChanged();
}

void IslandSurface::setFollowActiveScreen(bool follow)
{
    if (m_followActive == follow)
        return;
    m_followActive = follow;
#ifdef EYOT_HAVE_LAYERSHELLQT
    if (m_layerShell) {
        if (follow)
            m_layerShell->setWantsToBeOnActiveScreen(true);
        else
            m_layerShell->setScreen(m_screen);
    }
#endif
    Q_EMIT followActiveScreenChanged();
}

void IslandSurface::watchScreen(QScreen *s)
{
    disconnect(m_screenConnection);
    if (s) {
        m_screenConnection = connect(s, &QScreen::geometryChanged, this, [this] {
            m_needsReapply = true;
            Q_EMIT screenGeometryChanged();
        });
    }
}

QRect IslandSurface::screenGeometry() const
{
    QScreen *s = screen();
    return s ? s->geometry() : QRect();
}

QString IslandSurface::screenName() const
{
    QScreen *s = screen();
    return s ? s->name() : QString();
}

qreal IslandSurface::screenScale() const
{
    QScreen *s = screen();
    return s ? s->devicePixelRatio() : 1.0;
}

void IslandSurface::setSurfaceSize(const QSize &requested)
{
    const QSize size = requested.expandedTo(QSize(1, 1));
    if (size == m_requestedSize)
        return;
    m_requestedSize = size;
    Q_EMIT surfaceSizeChanged();
    applySizeIfAllowed();
}

void IslandSurface::setResizeAllowed(bool allowed)
{
    if (m_resizeAllowed == allowed)
        return;
    m_resizeAllowed = allowed;
    Q_EMIT resizeAllowedChanged();
    applySizeIfAllowed();
}

void IslandSurface::setResizePending(bool pending)
{
    if (m_resizePending == pending)
        return;
    m_resizePending = pending;
    Q_EMIT resizePendingChanged();
}

void IslandSurface::applySizeIfAllowed()
{
    if (size() == m_requestedSize) {
        setResizePending(false);
        return;
    }
    // A visible layer surface is resized only while the island is idle or
    // hidden: a resize is a configure round trip that shows stale frames.
    if (isVisible() && !m_resizeAllowed) {
        setResizePending(true);
        return;
    }
    setMinimumSize(m_requestedSize);
    setMaximumSize(m_requestedSize);
    resize(m_requestedSize);
    setResizePending(false);
    Q_EMIT appliedSizeChanged();
}

void IslandSurface::setKeyboardFocus(bool focus)
{
    if (m_keyboardFocus == focus)
        return;
    m_keyboardFocus = focus;
#ifdef EYOT_HAVE_LAYERSHELLQT
    // OnDemand only while a pinned card is open, so that Esc and focus-out
    // can close it; otherwise the island never takes keyboard focus.
    if (m_layerShell)
        m_layerShell->setKeyboardInteractivity(focus ? LayerShellQt::Window::KeyboardInteractivityOnDemand
                                                     : LayerShellQt::Window::KeyboardInteractivityNone);
#endif
    if (focus && isVisible())
        requestActivate();
    Q_EMIT keyboardFocusChanged();
}

void IslandSurface::setInputSlack(int slack)
{
    slack = std::clamp(slack, 0, 8);
    if (m_inputSlack == slack)
        return;
    m_inputSlack = slack;
    Q_EMIT inputSlackChanged();
}

void IslandSurface::setInputShape(const QVariant &shapes, const QVariant &holes)
{
    const QList<ShapeRect> list = parseShapes(shapes);
    const QRegion region = list.isEmpty() ? acceptNothingRegion()
                                          : Eyot::inputRegion(list, parseShapes(holes), m_inputSlack);
    if (region == m_inputRegion)
        return;
    m_inputRegion = region;
    ++m_maskUpdates;
    applyMask(false);
}

void IslandSurface::setBlurShape(const QVariant &shapes, const QVariant &clip)
{
    QRegion region = shapesRegion(parseShapes(shapes));
    if (clip.isValid() && !clip.isNull())
        region &= shapesRegion(parseShapes(clip));
    if (region == m_blurRegion)
        return;
    m_blurRegion = region;
    ++m_blurUpdates;
    applyBlur();
}

void IslandSurface::applyMask(bool force)
{
    if (force) {
        // Qt skips a mask equal to the one it already has, which may belong
        // to a previous wl_surface. Setting a different one-pixel region first
        // makes it send the real region to the current surface.
        const QRegion other = m_inputRegion == acceptNothingRegion() ? QRegion(1, 0, 1, 1) : acceptNothingRegion();
        QWindow::setMask(other);
    }
    QWindow::setMask(m_inputRegion);
}

void IslandSurface::applyBlur()
{
#ifdef EYOT_HAVE_KWINDOWSYSTEM
    if (!m_wayland)
        return;
    // Never enable blur with an empty region: that blurs the whole surface.
    if (m_blurRegion.isEmpty()) {
        if (m_blurOn)
            KWindowEffects::enableBlurBehind(this, false);
        m_blurOn = false;
        return;
    }
    KWindowEffects::enableBlurBehind(this, true, m_blurRegion);
    m_blurOn = true;
#endif
}

void IslandSurface::updateBlurAvailable()
{
    bool available = false;
#ifdef EYOT_HAVE_KWINDOWSYSTEM
    if (m_wayland)
        available = KWindowEffects::isEffectAvailable(KWindowEffects::BlurBehind);
#endif
    if (available == m_blurAvailable)
        return;
    m_blurAvailable = available;
    Q_EMIT blurAvailableChanged();
}

void IslandSurface::reapply()
{
    m_needsReapply = false;
    applyMask(true);
    applyBlur();
    updateBlurAvailable();
}

void IslandSurface::resetCounters()
{
    m_frames.storeRelaxed(0);
    m_maskUpdates = 0;
    m_blurUpdates = 0;
}

bool IslandSurface::event(QEvent *e)
{
    switch (e->type()) {
    case QEvent::PlatformSurface:
        if (static_cast<QPlatformSurfaceEvent *>(e)->surfaceEventType() == QPlatformSurfaceEvent::SurfaceCreated)
            m_needsReapply = true;
        break;
    case QEvent::Hide:
        // The Wayland surface goes away with the window; the next one needs
        // the input and blur regions again.
        m_needsReapply = true;
        break;
    default:
        break;
    }
    return QQuickWindow::event(e);
}

void IslandSurface::exposeEvent(QExposeEvent *e)
{
    QQuickWindow::exposeEvent(e);
    if (isExposed() && m_needsReapply)
        reapply();
}

} // namespace Eyot
