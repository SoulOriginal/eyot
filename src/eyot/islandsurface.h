// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QAtomicInteger>
#include <QPointer>
#include <QQmlParserStatus>
#include <QQuickWindow>
#include <QRegion>
#include <QScreen>
#include <QtQml/qqmlregistration.h>

namespace LayerShellQt {
class Window;
}

namespace Eyot {

// The constant-size transparent overlay surface of one output.
//
// On Wayland it is a layer-shell surface on the overlay layer, anchored to the
// top edge only (the compositor centres it), exclusive zone 0, no keyboard
// focus, scope "eyot"; all of that is set before the first show. Its size is
// changed only when `resizeAllowed` is true (island idle or hidden); a size
// requested earlier is kept pending. The input region follows the shapes given
// to setInputShape() (never empty: "nothing" is one pixel in the top-left
// corner), the blur region follows setBlurShape(); both are applied again
// after every show, output change and surface re-creation.
//
// The surface shows itself once its QML declaration is complete; QML must not
// set `visible`. Child items are placed in the content item as usual.
class IslandSurface : public QQuickWindow, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    QML_ELEMENT

    Q_PROPERTY(QScreen *targetScreen READ targetScreen WRITE setTargetScreen NOTIFY targetScreenChanged)
    Q_PROPERTY(bool followActiveScreen READ followActiveScreen WRITE setFollowActiveScreen NOTIFY followActiveScreenChanged)
    Q_PROPERTY(QSize surfaceSize READ surfaceSize WRITE setSurfaceSize NOTIFY surfaceSizeChanged)
    Q_PROPERTY(QSize appliedSize READ appliedSize NOTIFY appliedSizeChanged)
    Q_PROPERTY(bool resizeAllowed READ resizeAllowed WRITE setResizeAllowed NOTIFY resizeAllowedChanged)
    Q_PROPERTY(bool resizePending READ resizePending NOTIFY resizePendingChanged)
    Q_PROPERTY(QRect screenGeometry READ screenGeometry NOTIFY screenGeometryChanged)
    Q_PROPERTY(QString screenName READ screenName NOTIFY screenGeometryChanged)
    Q_PROPERTY(qreal screenScale READ screenScale NOTIFY screenGeometryChanged)
    Q_PROPERTY(bool keyboardFocus READ keyboardFocus WRITE setKeyboardFocus NOTIFY keyboardFocusChanged)
    Q_PROPERTY(int inputSlack READ inputSlack WRITE setInputSlack NOTIFY inputSlackChanged)
    Q_PROPERTY(bool blurAvailable READ blurAvailable NOTIFY blurAvailableChanged)
    Q_PROPERTY(bool layerShell READ layerShell CONSTANT)

public:
    explicit IslandSurface(QWindow *parent = nullptr);
    ~IslandSurface() override;

    QScreen *targetScreen() const;
    void setTargetScreen(QScreen *screen);
    bool followActiveScreen() const { return m_followActive; }
    void setFollowActiveScreen(bool follow);

    QSize surfaceSize() const { return m_requestedSize; }
    void setSurfaceSize(const QSize &size);
    QSize appliedSize() const { return size(); }
    bool resizeAllowed() const { return m_resizeAllowed; }
    void setResizeAllowed(bool allowed);
    bool resizePending() const { return m_resizePending; }

    QRect screenGeometry() const;
    QString screenName() const;
    qreal screenScale() const;

    bool keyboardFocus() const { return m_keyboardFocus; }
    void setKeyboardFocus(bool focus);
    int inputSlack() const { return m_inputSlack; }
    void setInputSlack(int slack);
    bool blurAvailable() const { return m_blurAvailable; }
    bool layerShell() const { return m_layerShell != nullptr; }

    // Input region: the union of the shapes ({x, y, width, height, radius} in
    // window coordinates), grown by inputSlack, without the `holes` (clicks there
    // reach the surface beneath); an empty list accepts nothing.
    Q_INVOKABLE void setInputShape(const QVariant &shapes, const QVariant &holes = QVariant());
    // Blur region: the union of the shapes, intersected with the union of
    // `clip` when given (from ∩ to during a transition). Empty: no blur.
    Q_INVOKABLE void setBlurShape(const QVariant &shapes, const QVariant &clip = QVariant());

    QRegion inputRegion() const { return m_inputRegion; }
    QRegion blurRegion() const { return m_blurRegion; }

    // Counters for the debug interface.
    quint64 frames() const { return m_frames.loadRelaxed(); }
    quint64 maskUpdates() const { return m_maskUpdates; }
    quint64 blurUpdates() const { return m_blurUpdates; }
    void resetCounters();

    void classBegin() override;
    void componentComplete() override;

Q_SIGNALS:
    void targetScreenChanged();
    void followActiveScreenChanged();
    void surfaceSizeChanged();
    void appliedSizeChanged();
    void resizeAllowedChanged();
    void resizePendingChanged();
    void screenGeometryChanged();
    void keyboardFocusChanged();
    void inputSlackChanged();
    void blurAvailableChanged();

protected:
    bool event(QEvent *event) override;
    void exposeEvent(QExposeEvent *event) override;

private:
    void applySizeIfAllowed();
    void setResizePending(bool pending);
    void applyMask(bool force);
    void applyBlur();
    void reapply();
    void updateBlurAvailable();
    void watchScreen(QScreen *screen);

    LayerShellQt::Window *m_layerShell = nullptr;
    bool m_wayland = false;
    bool m_complete = false;
    QPointer<QScreen> m_screen;
    QMetaObject::Connection m_screenConnection;
    bool m_followActive = false;
    QSize m_requestedSize{1, 1};
    bool m_resizeAllowed = false;
    bool m_resizePending = false;
    bool m_keyboardFocus = false;
    int m_inputSlack = 1;
    bool m_needsReapply = true;
    QRegion m_inputRegion;
    QRegion m_blurRegion;
    bool m_blurOn = false;
    bool m_blurAvailable = false;
    QAtomicInteger<quint64> m_frames = 0;
    quint64 m_maskUpdates = 0;
    quint64 m_blurUpdates = 0;
};

} // namespace Eyot
