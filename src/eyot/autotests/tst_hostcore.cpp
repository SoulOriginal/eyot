// SPDX-License-Identifier: GPL-3.0-or-later
//
// Unit tests of the host's C++ rules that need no bus and no window: the
// payload walk, the rate limit, image path checks, shape
// regions for the input mask and blur and D-Bus output typing.

#include "dbustyping.h"
#include "pathcheck.h"
#include "payload.h"
#include "ratelimit.h"
#include "shaperegion.h"

#include <QDBusObjectPath>
#include <QDBusUnixFileDescriptor>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

using namespace Eyot;

class TestHostCore : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void payloadAcceptsTypicalActivity()
    {
        PayloadWalker w;
        const QVariantMap slot{{QStringLiteral("type"), QStringLiteral("ring")}, {QStringLiteral("value"), 0.5}};
        const QVariantMap activity{{QStringLiteral("title"), QStringLiteral("Backup")},
                                   {QStringLiteral("progress"), 0.4},
                                   {QStringLiteral("trailing"), slot}};
        QVariant out;
        QVERIFY(w.addString(QStringLiteral("myapp.backup")));
        QVERIFY(w.add(activity, &out));
        QCOMPARE(out.toMap().value(QStringLiteral("trailing")).toMap().value(QStringLiteral("type")).toString(),
                 QStringLiteral("ring"));
        QVERIFY(w.bytes() > 0 && w.bytes() < 400);
    }

    void payloadRejectsLargeStrings()
    {
        PayloadWalker w;
        const QVariantMap activity{{QStringLiteral("body"), QString(16 * 1024, QLatin1Char('x'))}};
        QVERIFY(!w.add(activity, nullptr));
        QCOMPARE(w.error(), PayloadWalker::Error::TooLarge);
    }

    void payloadCountsUtf8Bytes()
    {
        // 6000 Cyrillic letters are 12000 bytes: fine; 9000 are 18000: too large.
        PayloadWalker ok;
        QVERIFY(ok.add(QVariantMap{{QStringLiteral("t"), QString(6000, QChar(0x0436))}}, nullptr));
        PayloadWalker big;
        QVERIFY(!big.add(QVariantMap{{QStringLiteral("t"), QString(9000, QChar(0x0436))}}, nullptr));
    }

    void payloadRejectsDeepNesting()
    {
        QVariantMap v{{QStringLiteral("leaf"), 1}};
        for (int i = 0; i < 6; ++i)
            v = QVariantMap{{QStringLiteral("n"), v}};
        PayloadWalker w;  // 7 levels of maps
        QVERIFY(!w.add(v, nullptr));
        QCOMPARE(w.error(), PayloadWalker::Error::TooDeep);

        QVariantMap six{{QStringLiteral("leaf"), 1}};
        for (int i = 0; i < 5; ++i)
            six = QVariantMap{{QStringLiteral("n"), six}};
        PayloadWalker w6;
        QVERIFY(w6.add(six, nullptr));
    }

    void payloadRejectsTooManyEntries()
    {
        QVariantList list;
        for (int i = 0; i < 300; ++i)
            list.append(i);
        PayloadWalker w;
        QVERIFY(!w.add(QVariantMap{{QStringLiteral("l"), list}}, nullptr));
        QCOMPARE(w.error(), PayloadWalker::Error::TooManyEntries);
    }

    // Nested QDBusArgument values only exist in messages read from a bus;
    // their demarshalling is covered by the API tests on a private bus.

    void payloadStrictAndLenientPaths()
    {
        const QVariantMap in{{QStringLiteral("p"), QVariant::fromValue(QDBusObjectPath(QStringLiteral("/a/b")))}};
        QVariant strict;
        QVERIFY(PayloadWalker().add(in, &strict));
        QCOMPARE(strict.toMap().value(QStringLiteral("p")).metaType().id(), qMetaTypeId<QDBusObjectPath>());
        QCOMPARE(demarshal(in).toMap().value(QStringLiteral("p")).toString(), QStringLiteral("/a/b"));

        PayloadWalker fd;
        QVERIFY(!fd.add(QVariantMap{{QStringLiteral("f"), QVariant::fromValue(QDBusUnixFileDescriptor())}}, nullptr));
        QCOMPARE(fd.error(), PayloadWalker::Error::BadType);
    }

    void rateLimitBurstAndRefill()
    {
        RateLimiter r(20, 40);
        const QString c = QStringLiteral(":1.7");
        for (int i = 0; i < 40; ++i)
            QVERIFY(r.take(c, 1000));
        QVERIFY(!r.take(c, 1000));         // burst used up
        QVERIFY(!r.take(c, 1040));         // 0.8 token after 40 ms
        QVERIFY(r.take(c, 1050));          // 1 token after 50 ms
        QVERIFY(r.take(QStringLiteral(":1.8"), 1050));  // separate bucket
        r.forget(c);
        QVERIFY(r.take(c, 1050));
        QCOMPARE(r.clientCount(), 2);
    }

    void pathCheckAcceptsImagesOnly()
    {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString png = dir.filePath(QStringLiteral("a.png"));
        QFile f(png);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("\x89PNG\r\n\x1a\n0000");
        f.close();
        const QString svg = dir.filePath(QStringLiteral("b.svg"));
        QFile s(svg);
        QVERIFY(s.open(QIODevice::WriteOnly));
        s.write("<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\"/>");
        s.close();
        const QString txt = dir.filePath(QStringLiteral("c.png"));
        QFile t(txt);
        QVERIFY(t.open(QIODevice::WriteOnly));
        t.write("not an image");
        t.close();
        const QString link = dir.filePath(QStringLiteral("link.png"));
        QVERIFY(QFile::link(png, link));

        QVERIFY(checkImageFile(png).ok);
        QVERIFY(checkImageFile(svg).ok);
        QCOMPARE(checkImageFile(link).canonical, QFileInfo(png).canonicalFilePath());
        QVERIFY(!checkImageFile(txt).ok);
        QVERIFY(!checkImageFile(QStringLiteral("a.png")).ok);              // relative
        QVERIFY(!checkImageFile(QStringLiteral("file:///tmp/a.png")).ok);  // URL
        QVERIFY(!checkImageFile(QStringLiteral("/proc/self/status")).ok);
        QVERIFY(!checkImageFile(QStringLiteral("/dev/zero")).ok);
        QVERIFY(!checkImageFile(dir.path()).ok);                           // directory
        QVERIFY(!checkImageFile(png, 4).ok);                               // too large
    }

    void shapeRegionsRoundAndGrow()
    {
        const ShapeRect pill{100, 6, 120, 34, 17};
        const QRegion r = roundedRegion(pill);
        QCOMPARE(r.boundingRect(), QRect(100, 6, 120, 34));
        QVERIFY(r.contains(QPoint(160, 20)));
        QVERIFY(!r.contains(QPoint(100, 6)));   // the rounded corner is out
        const QRegion grown = roundedRegion(pill, 2);
        QCOMPARE(grown.boundingRect(), QRect(98, 4, 124, 38));

        QVERIFY(roundedRegion(ShapeRect{0, 0, 10, 10, 50}).boundingRect() == QRect(0, 0, 10, 10));
        QCOMPARE(acceptNothingRegion(), QRegion(0, 0, 1, 1));
        QVERIFY(!acceptNothingRegion().isEmpty());  // empty would mean "everything"
    }

    void inputRegionWithHoles()
    {
        // a compact pill whose clock in the middle lets clicks through
        const ShapeRect pill{100, 6, 300, 34, 17};
        const ShapeRect clock{230, 6, 40, 34, 0};
        const QRegion r = inputRegion({pill}, {clock}, 1);
        QVERIFY(r.contains(QPoint(150, 20)));    // the leading part
        QVERIFY(r.contains(QPoint(350, 20)));    // the trailing part
        QVERIFY(!r.contains(QPoint(250, 20)));   // the clock
        QVERIFY(r.contains(QPoint(250, 5)));     // the slack above the shape stays
        // no holes: the plain union grown by the slack
        QCOMPARE(inputRegion({pill}, {}, 1), shapesRegion({pill}, 1));
        // a hole over everything: nothing is accepted, never "everything"
        const QRegion none = inputRegion({pill}, {ShapeRect{0, 0, 1000, 100, 0}}, 1);
        QCOMPARE(none, acceptNothingRegion());
        // the resting capsule passes all its clicks: the view sends the hole with the same
        // one-pixel slack as the shape (and the surface's own slack is 0)
        const ShapeRect grown{99, 5, 302, 36, 17};
        QCOMPARE(inputRegion({grown}, {grown}, 0), acceptNothingRegion());
    }

    void shapeParsingFromQml()
    {
        const QVariantList list{
            QVariantMap{{QStringLiteral("x"), 10}, {QStringLiteral("y"), 6}, {QStringLiteral("width"), 37},
                        {QStringLiteral("height"), 37}, {QStringLiteral("radius"), 18.5}},
            QVariantMap{{QStringLiteral("x"), 0}, {QStringLiteral("width"), 0}, {QStringLiteral("height"), 5}},
            QRectF(50, 6, 20, 10),
        };
        const QList<ShapeRect> shapes = parseShapes(list);
        QCOMPARE(shapes.size(), 2);  // the zero-width entry is skipped
        QCOMPARE(shapesRegion(shapes).boundingRect(), QRect(10, 6, 60, 37));
    }

    void dbusTypingOfActivities()
    {
        DBusTyping::registerTypes();
        const QVariantMap in{
            {QStringLiteral("id"), QStringLiteral("x")},
            {QStringLiteral("created"), 1700000000123.0},
            {QStringLiteral("progress"), 1},
            {QStringLiteral("token"), QStringLiteral("secret-secret-secret")},
            {QStringLiteral("owner"), QStringLiteral(":1.2")},
            {QStringLiteral("trailing"), QVariantMap{{QStringLiteral("type"), QStringLiteral("countdown")},
                                                     {QStringLiteral("value"), 1700000060000.0}}},
            {QStringLiteral("actions"), QVariantList{QVariantMap{{QStringLiteral("id"), QStringLiteral("ok")}}}},
        };
        const QVariantMap out = DBusTyping::activityToDBus(in);
        QCOMPARE(out.value(QStringLiteral("created")).metaType().id(), int(QMetaType::LongLong));
        QCOMPARE(out.value(QStringLiteral("created")).toLongLong(), 1700000000123LL);
        QCOMPARE(out.value(QStringLiteral("progress")).metaType().id(), int(QMetaType::Double));
        QVERIFY(!out.contains(QStringLiteral("token")));
        QVERIFY(!out.contains(QStringLiteral("owner")));
        QCOMPARE(out.value(QStringLiteral("trailing")).toMap().value(QStringLiteral("value")).metaType().id(),
                 int(QMetaType::LongLong));
        QCOMPARE(out.value(QStringLiteral("actions")).metaType(), QMetaType::fromType<QList<QVariantMap>>());

        const QVariantMap state = DBusTyping::stateToDBus({{QStringLiteral("view"), QStringLiteral("minimal")},
                                                           {QStringLiteral("secondary"), QVariantList{QStringLiteral("b")}},
                                                           {QStringLiteral("count"), 2.0}});
        QCOMPARE(state.value(QStringLiteral("count")).metaType().id(), int(QMetaType::UInt));
        QCOMPARE(state.value(QStringLiteral("secondary")).toStringList(), QStringList{QStringLiteral("b")});
        QCOMPARE(DBusTyping::stateToDBus({}).value(QStringLiteral("view")).toString(), QStringLiteral("idle"));
    }

    void dbusTypingForBridgeCalls()
    {
        bool ok = false;
        QCOMPARE(DBusTyping::splitSignature(QStringLiteral("oxa{sv}as"), &ok),
                 (QStringList{QStringLiteral("o"), QStringLiteral("x"), QStringLiteral("a{sv}"), QStringLiteral("as")}));
        QVERIFY(ok);
        DBusTyping::splitSignature(QStringLiteral("a{s"), &ok);
        QVERIFY(!ok);

        QVariant v;
        QVERIFY(DBusTyping::toDBus(12.0, QStringLiteral("x"), &v, nullptr));
        QCOMPARE(v.metaType().id(), int(QMetaType::LongLong));
        QVERIFY(DBusTyping::toDBus(QStringLiteral("/org/x"), QStringLiteral("o"), &v, nullptr));
        QCOMPARE(v.metaType().id(), qMetaTypeId<QDBusObjectPath>());
        QVERIFY(DBusTyping::toDBusVariant(0.5, QStringLiteral("d"), &v, nullptr));
        QCOMPARE(qvariant_cast<QDBusVariant>(v).variant().metaType().id(), int(QMetaType::Double));
        QVERIFY(!DBusTyping::toDBus(1, QStringLiteral("(ii)"), &v, nullptr));
    }
};

QTEST_GUILESS_MAIN(TestHostCore)
#include "tst_hostcore.moc"
