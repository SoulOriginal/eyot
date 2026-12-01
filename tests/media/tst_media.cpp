// SPDX-License-Identifier: GPL-3.0-or-later
//
// Media source C++ parts: the spectrum analyser bridge
// against a fake analyser script, and the remote cover-art cache against a
// local HTTP server. Invented data only.

#include "artcache.h"
#include "mediaspectrum.h"

#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTest>

using namespace Eyot;

namespace {

const QByteArray kPng = QByteArray("\x89PNG\r\n\x1a\n", 8) + QByteArray(64, 'p');

// Answers GET /<name> with canned responses; counts requests.
class TinyServer : public QTcpServer
{
public:
    int hits = 0;
    QByteArray respond(const QByteArray &path)
    {
        auto http = [](const QByteArray &status, const QByteArray &headers, const QByteArray &body) {
            return "HTTP/1.1 " + status + "\r\nConnection: close\r\n" + headers
                + "Content-Length: " + QByteArray::number(body.size()) + "\r\n\r\n" + body;
        };
        if (path == "/cover.png")
            return http("200 OK", "Content-Type: image/png\r\n", kPng);
        if (path == "/page.html")
            return http("200 OK", "Content-Type: text/html\r\n", "<html></html>");
        if (path == "/missing.png")
            return http("404 Not Found", "", "");
        if (path == "/huge.png")
            return "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 9000000\r\n\r\n" + kPng;
        if (path == "/away.png")
            return http("302 Found", "Location: http://10.1.2.3/cover.png\r\n", "");
        return http("500 Oops", "", "");
    }

protected:
    void incomingConnection(qintptr fd) override
    {
        auto *s = new QTcpSocket(this);
        s->setSocketDescriptor(fd);
        connect(s, &QTcpSocket::readyRead, s, [this, s] {
            const QByteArray req = s->readAll();
            const QList<QByteArray> line = req.left(req.indexOf("\r\n")).split(' ');
            ++hits;
            s->write(respond(line.value(1)));
            s->disconnectFromHost();
        });
    }
};

} // namespace

class TestMedia : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_runtime.isValid());
        QVERIFY(m_bin.isValid());
        QFile::setPermissions(m_runtime.path(), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        qputenv("XDG_RUNTIME_DIR", m_runtime.path().toUtf8());
        QVERIFY(QFile::copy(QStringLiteral(EYOT_MEDIA_TEST_DIR "/fake-cava"), m_bin.path() + QStringLiteral("/cava")));
        QFile::setPermissions(m_bin.path() + QStringLiteral("/cava"),
                              QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        m_path = qgetenv("PATH");
        m_log = m_runtime.path() + QStringLiteral("/fake-cava.log");
        qputenv("EYOT_FAKE_CAVA_LOG", m_log.toUtf8());
    }

    void cleanup()
    {
        qputenv("PATH", m_path);
    }

    void configText()
    {
        const QByteArray c = MediaSpectrum::configText(4, 20, QStringLiteral("/run/x/spectrum-1.fifo"));
        QVERIFY(c.contains("bars = 4\n"));
        QVERIFY(c.contains("framerate = 20\n"));
        QVERIFY(c.contains("method = raw\n"));
        QVERIFY(c.contains("raw_target = /run/x/spectrum-1.fifo\n"));
        QVERIFY(c.contains("bit_format = 8bit\n"));
        QVERIFY(c.contains("channels = mono\n"));
        QVERIFY(MediaSpectrum::configText(99, 500, QString()).contains("bars = 16\n"));
        QVERIFY(MediaSpectrum::configText(99, 500, QString()).contains("framerate = 60\n"));
    }

    // Bars are normalised to the recent overall level, not to the volume.
    void normalise()
    {
        qreal peak = 0;
        QList<qreal> l = MediaSpectrum::normalise(QByteArray("\x20\x40", 2), &peak);
        QCOMPARE(l.size(), 2);
        QVERIFY(qAbs(peak - 64.0 / 255) < 1e-9);
        QVERIFY(qAbs(l.at(1) - 1.0) < 1e-9);
        QVERIFY(qAbs(l.at(0) - 0.5) < 1e-9);
        l = MediaSpectrum::normalise(QByteArray("\x00\x00", 2), &peak);   // silence: the peak decays
        QVERIFY(peak < 64.0 / 255 && peak > 0.2);
        QCOMPARE(l.at(0), 0.0);
        qreal quiet = 0;
        l = MediaSpectrum::normalise(QByteArray("\x05", 1), &quiet);       // never blown up from noise
        QVERIFY(l.at(0) < 0.2);
    }

    // Started only while enabled, active and available; frames arrive through the
    // FIFO; stopped (and its files removed) as soon as one condition goes.
    void spectrumRunsOnlyWhileWanted()
    {
        qputenv("PATH", m_bin.path().toUtf8() + ':' + m_path);
        MediaSpectrum s;
        QSignalSpy available(&s, &MediaSpectrum::availableChanged);
        QTRY_VERIFY(s.available());                     // looked up even while off
        s.setBars(5);
        s.setActive(true);
        QTest::qWait(200);
        QVERIFY(!s.running());                          // the switch is off
        s.setEnabled(true);
        QTRY_VERIFY_WITH_TIMEOUT(s.running(), 5000);
        QCOMPARE(s.levels().size(), 5);
        QVERIFY(s.levels().at(0) > 0.9);
        QFile log(m_log);
        QVERIFY(log.open(QIODevice::ReadOnly));
        const QByteArray args = log.readAll().trimmed();
        QVERIFY(args.startsWith("-p " + m_runtime.path().toUtf8() + "/eyot/spectrum-"));
        QVERIFY(QFileInfo(m_runtime.path() + QStringLiteral("/eyot")).permissions()
                == (QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner
                    | QFile::ReadUser | QFile::WriteUser | QFile::ExeUser));
        s.setActive(false);
        QVERIFY(!s.running());
        QVERIFY(s.levels().isEmpty());
        QTRY_VERIFY_WITH_TIMEOUT(QDir(m_runtime.path() + QStringLiteral("/eyot"))
                                     .entryList({QStringLiteral("spectrum-*")}, QDir::System | QDir::Files).isEmpty(), 5000);
        // Again, with another number of bars.
        s.setBars(3);
        s.setActive(true);
        QTRY_VERIFY_WITH_TIMEOUT(s.running() && s.levels().size() == 3, 5000);
        s.setEnabled(false);
        QVERIFY(!s.running());
    }

    void spectrumWithoutAnalyser()
    {
        qputenv("PATH", "/nonexistent");
        MediaSpectrum s;
        s.setEnabled(true);
        s.setActive(true);
        QTest::qWait(300);
        QVERIFY(!s.available());
        QVERIFY(!s.running());
    }

    void urlRules_data()
    {
        QTest::addColumn<QString>("url");
        QTest::addColumn<bool>("allowed");
        QTest::newRow("https") << "https://img.example.org/a.jpg" << true;
        QTest::newRow("http") << "http://img.example.org/a.jpg" << true;
        QTest::newRow("default port") << "https://img.example.org:443/a.jpg" << true;
        QTest::newRow("public ip") << "https://93.184.216.34/a.jpg" << true;
        QTest::newRow("ftp") << "ftp://img.example.org/a.jpg" << false;
        QTest::newRow("file") << "file:///etc/passwd" << false;
        QTest::newRow("user info") << "https://u:p@img.example.org/a.jpg" << false;
        QTest::newRow("other port") << "https://img.example.org:8443/a.jpg" << false;
        QTest::newRow("localhost") << "http://localhost/a.jpg" << false;
        QTest::newRow("loopback") << "http://127.0.0.1/a.jpg" << false;
        QTest::newRow("loopback v6") << "http://[::1]/a.jpg" << false;
        QTest::newRow("private") << "http://172.16.5.4/a.jpg" << false;
        QTest::newRow("private 10") << "http://10.1.2.3/a.jpg" << false;
        QTest::newRow("link local") << "http://169.254.1.1/a.jpg" << false;
        QTest::newRow("ula") << "http://[fd00::1]/a.jpg" << false;
        QTest::newRow("dot local") << "http://printer.local/a.jpg" << false;
        QTest::newRow("single label") << "http://router/a.jpg" << false;
        QTest::newRow("too long") << "https://img.example.org/" + QString(3000, QLatin1Char('a')) << false;
    }

    void urlRules()
    {
        QFETCH(QString, url);
        QFETCH(bool, allowed);
        QString why;
        QCOMPARE(ArtCache::urlAllowed(QUrl(url), &why), allowed);
        QCOMPARE(why.isEmpty(), allowed);
    }

    void helpers()
    {
        QCOMPARE(ArtCache::cacheName(QStringLiteral("https://a.example.org/x")).size(), 64 + 4);
        QVERIFY(ArtCache::cacheName(QStringLiteral("a")) != ArtCache::cacheName(QStringLiteral("b")));
        QVERIFY(ArtCache::isImageData(kPng));
        QVERIFY(ArtCache::isImageData(QByteArray("\xff\xd8\xff\xe0", 4)));
        QVERIFY(!ArtCache::isImageData("<svg"));
        QVERIFY(!ArtCache::isImageData(QByteArray()));
    }

    // The cache directory stays under its size, the least recently used go first.
    void trimKeepsNewest()
    {
        QTemporaryDir dir;
        const QDateTime now = QDateTime::currentDateTime();
        for (int i = 0; i < 4; ++i) {
            QFile f(dir.path() + QStringLiteral("/f%1.img").arg(i));
            QVERIFY(f.open(QIODevice::WriteOnly));
            f.write(QByteArray(1000, 'x'));
            f.flush();
            f.setFileTime(now.addSecs(-100 + i * 10), QFileDevice::FileModificationTime);
        }
        QCOMPARE(ArtCache::trim(dir.path(), 2500), qint64(2000));
        const QStringList left = QDir(dir.path()).entryList(QDir::Files, QDir::Name);
        QCOMPARE(left, (QStringList{QStringLiteral("f2.img"), QStringLiteral("f3.img")}));
    }

    void fetchAndCache()
    {
        TinyServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        ArtCache::setAllowLoopbackForTests(true);
        QTemporaryDir dir;
        ArtCache cache;
        cache.setDirectory(dir.path() + QStringLiteral("/art"));
        QSignalSpy ready(&cache, &ArtCache::ready);
        QSignalSpy failed(&cache, &ArtCache::failed);
        const QString base = QStringLiteral("http://127.0.0.1:%1").arg(server.serverPort());

        cache.request(base + QStringLiteral("/cover.png"));       // off: never fetched
        QCOMPARE(failed.size(), 1);
        QCOMPARE(server.hits, 0);
        cache.setEnabled(true);

        cache.request(base + QStringLiteral("/cover.png"));
        QTRY_COMPARE(ready.size(), 1);
        const QString path = ready.at(0).at(1).toString();
        QVERIFY(path.startsWith(dir.path() + QStringLiteral("/art/")));
        QFile f(path);
        QVERIFY(f.open(QIODevice::ReadOnly));
        QCOMPARE(f.readAll(), kPng);
        QCOMPARE(f.permissions() & (QFile::ReadGroup | QFile::ReadOther | QFile::WriteGroup | QFile::WriteOther),
                 QFile::Permissions());
        QCOMPARE(server.hits, 1);

        cache.request(base + QStringLiteral("/cover.png"));       // from the cache
        QTRY_COMPARE(ready.size(), 2);
        QCOMPARE(server.hits, 1);

        const QStringList bad = {QStringLiteral("/page.html"), QStringLiteral("/missing.png"),
                                 QStringLiteral("/huge.png"), QStringLiteral("/away.png")};
        for (const QString &p : bad) {
            const int before = failed.size();
            cache.request(base + p);
            QTRY_COMPARE(failed.size(), before + 1);
            QCOMPARE(failed.last().at(0).toString(), base + p);
        }
        QVERIFY(failed.at(failed.size() - 1).at(1).toString().contains(QLatin1String("redirect refused")));
        QCOMPARE(ready.size(), 2);
        ArtCache::setAllowLoopbackForTests(false);
    }

private:
    QTemporaryDir m_runtime;
    QTemporaryDir m_bin;
    QByteArray m_path;
    QString m_log;
};

QTEST_GUILESS_MAIN(TestMedia)
#include "tst_media.moc"
