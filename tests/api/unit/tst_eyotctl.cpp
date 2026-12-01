// SPDX-License-Identifier: GPL-3.0-or-later
//
// Unit tests of eyotctl: durations, progress, actions, argument parsing, JSON
// typing (the D-Bus types eyotctl sends), output and the token store.

#include "cli.h"
#include "duration.h"
#include "keyschema.h"
#include "output.h"
#include "tokenstore.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QRegularExpression>
#include <QTest>

#include <sys/stat.h>

using namespace eyotctl;

class TstEyotctl : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase() { registerDBusTypes(); }

    void durations_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<bool>("ok");
        QTest::addColumn<double>("seconds");
        QTest::newRow("plain") << "90" << true << 90.0;
        QTest::newRow("fraction") << "1.5" << true << 1.5;
        QTest::newRow("seconds") << "90s" << true << 90.0;
        QTest::newRow("minutes") << "25m" << true << 1500.0;
        QTest::newRow("hours") << "2h" << true << 7200.0;
        QTest::newRow("h and m") << "1h30m" << true << 5400.0;
        QTest::newRow("h m s") << "1h30m15s" << true << 5415.0;
        QTest::newRow("m and s") << "2m5s" << true << 125.0;
        QTest::newRow("fractional unit") << "0.5m" << true << 30.0;
        QTest::newRow("m:ss") << "10:00" << true << 600.0;
        QTest::newRow("m:ss long") << "90:30" << true << 5430.0;
        QTest::newRow("h:mm:ss") << "1:30:00" << true << 5400.0;
        QTest::newRow("spaces") << " 5m " << true << 300.0;
        QTest::newRow("zero") << "0" << true << 0.0;
        QTest::newRow("empty") << "" << false << 0.0;
        QTest::newRow("negative") << "-5" << false << 0.0;
        QTest::newRow("word") << "soon" << false << 0.0;
        QTest::newRow("bad seconds") << "1:60" << false << 0.0;
        QTest::newRow("bad order") << "5m1h" << false << 0.0;
        QTest::newRow("unit only") << "m" << false << 0.0;
        QTest::newRow("trailing junk") << "5mx" << false << 0.0;
        QTest::newRow("comma") << "1,5" << false << 0.0;
    }

    void durations()
    {
        QFETCH(QString, text);
        QFETCH(bool, ok);
        QFETCH(double, seconds);
        double out = -1;
        QCOMPARE(parseDuration(text, &out), ok);
        if (ok)
            QCOMPARE(out, seconds);
    }

    void progress_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<bool>("ok");
        QTest::addColumn<double>("value");
        QTest::newRow("fraction") << "0.4" << true << 0.4;
        QTest::newRow("percent") << "40%" << true << 0.4;
        QTest::newRow("hundred") << "100%" << true << 1.0;
        QTest::newRow("one") << "1" << true << 1.0;
        QTest::newRow("zero") << "0" << true << 0.0;
        QTest::newRow("none") << "-1" << true << -1.0;
        QTest::newRow("over") << "1.5" << false << 0.0;
        QTest::newRow("over percent") << "150%" << false << 0.0;
        QTest::newRow("negative") << "-0.5" << false << 0.0;
        QTest::newRow("word") << "half" << false << 0.0;
    }

    void progress()
    {
        QFETCH(QString, text);
        QFETCH(bool, ok);
        QFETCH(double, value);
        double out = 0;
        QCOMPARE(parseProgress(text, &out), ok);
        if (ok)
            QCOMPARE(out, value);
    }

    void clock()
    {
        QCOMPARE(formatClock(0), QStringLiteral("0:00"));
        QCOMPARE(formatClock(65), QStringLiteral("1:05"));
        QCOMPARE(formatClock(3599), QStringLiteral("59:59"));
        QCOMPARE(formatClock(3600), QStringLiteral("1:00:00"));
        QCOMPARE(formatClock(5415), QStringLiteral("1:30:15"));
        QCOMPARE(formatClock(-3), QStringLiteral("0:00"));
    }

    void actions()
    {
        QVariantMap a;
        QString error;
        QVERIFY(parseAction(QStringLiteral("deploy:Deploy"), &a, &error));
        QCOMPARE(a.value(QStringLiteral("id")).toString(), QStringLiteral("deploy"));
        QCOMPARE(a.value(QStringLiteral("label")).toString(), QStringLiteral("Deploy"));
        QVERIFY(!a.contains(QStringLiteral("icon")));

        a.clear();
        QVERIFY(parseAction(QStringLiteral("stop:Stop now:process-stop"), &a, &error));
        QCOMPARE(a.value(QStringLiteral("label")).toString(), QStringLiteral("Stop now"));
        QCOMPARE(a.value(QStringLiteral("icon")).toString(), QStringLiteral("process-stop"));

        a.clear();
        QVERIFY(parseAction(QStringLiteral("ratio:1:2:"), &a, &error));
        QCOMPARE(a.value(QStringLiteral("label")).toString(), QStringLiteral("1:2"));
        QVERIFY(!a.contains(QStringLiteral("icon")));

        for (const char *bad : {"nolabel", ":Label", "a:", "bad id:Label", "x:", ""}) {
            QVariantMap b;
            QVERIFY2(!parseAction(QString::fromLatin1(bad), &b, &error), bad);
            QVERIFY(!error.isEmpty());
        }
    }

    void ids()
    {
        QVERIFY(isValidId(QStringLiteral("myscript.build")));
        QVERIFY(isValidId(QStringLiteral("a-1")));
        QVERIFY(isValidId(QStringLiteral("x:y_z-1.2")));
        QVERIFY(isValidId(QString(64, QLatin1Char('a'))));
        QVERIFY(!isValidId(QString(65, QLatin1Char('a'))));
        QVERIFY(!isValidId(QString()));
        QVERIFY(!isValidId(QStringLiteral("has space")));
        QVERIFY(!isValidId(QStringLiteral("a/b")));
    }

    void arguments()
    {
        const QList<OptionSpec> specs = {{QStringLiteral("title"), true, false},
                                         {QStringLiteral("action"), true, true},
                                         {QStringLiteral("wait"), false, false}};
        ParsedArgs p;
        QString error;
        QVERIFY(parseArgs({QStringLiteral("--title"), QStringLiteral("-1"), QStringLiteral("--action=a:A"),
                           QStringLiteral("--action"), QStringLiteral("b:B"), QStringLiteral("--wait"),
                           QStringLiteral("ID")},
                          specs, false, &p, &error));
        QCOMPARE(p.value(QStringLiteral("title")), QStringLiteral("-1"));
        QCOMPARE(p.values.value(QStringLiteral("action")), QStringList({QStringLiteral("a:A"), QStringLiteral("b:B")}));
        QVERIFY(p.has(QStringLiteral("wait")));
        QCOMPARE(p.positionals, QStringList{QStringLiteral("ID")});

        ParsedArgs q;
        QVERIFY(!parseArgs({QStringLiteral("--title"), QStringLiteral("a"), QStringLiteral("--title"), QStringLiteral("b")},
                           specs, false, &q, &error));
        ParsedArgs r;
        QVERIFY(!parseArgs({QStringLiteral("--wait=yes")}, specs, false, &r, &error));
        ParsedArgs t;
        QVERIFY(!parseArgs({QStringLiteral("-x")}, specs, false, &t, &error));
        ParsedArgs u;
        QVERIFY(!parseArgs({QStringLiteral("--title")}, specs, false, &u, &error));

        // Command mode ("run"): the first positional starts the command.
        ParsedArgs run;
        QVERIFY(parseArgs({QStringLiteral("--title"), QStringLiteral("T"), QStringLiteral("make"),
                           QStringLiteral("--title"), QStringLiteral("-j8")},
                          specs, true, &run, &error));
        QCOMPARE(run.command, QStringList({QStringLiteral("make"), QStringLiteral("--title"), QStringLiteral("-j8")}));
        ParsedArgs dash;
        QVERIFY(parseArgs({QStringLiteral("--"), QStringLiteral("--weird"), QStringLiteral("x")}, specs, true, &dash, &error));
        QCOMPARE(dash.command, QStringList({QStringLiteral("--weird"), QStringLiteral("x")}));
    }

    void jsonTyping()
    {
        const QByteArray json = R"({
            "title": "Print queue",
            "countdown": 1893456000000,
            "countup": 5.7,
            "progress": 1,
            "relevance": 2,
            "sticky": true,
            "trailing": {"type": "text", "value": "3 left", "color": "#ff0000"},
            "minimal": {"type": "ring", "value": 1},
            "leading": {"type": "countdown", "value": 1893456000000.0},
            "expanded": {"layout": "list",
                         "center": [{"type": "text", "value": "a"}, {"type": "progress", "value": 0}],
                         "bottom": {"type": "glyph", "value": "check"}},
            "actions": [{"id": "ok", "label": "OK", "toggled": false}],
            "final": {"progress": 0},
            "futureInt": 7,
            "futureFloat": 0.25,
            "futureList": ["a", "b"],
            "futureObjects": [{"k": 1}],
            "futureMixed": [1, "x"]
        })";
        QVariantMap map;
        QString error;
        QVERIFY2(jsonToActivity(QJsonDocument::fromJson(json).object(), &map, &error), qPrintable(error));

        auto type = [](const QVariant &v) { return v.metaType().id(); };
        QCOMPARE(type(map[QStringLiteral("title")]), int(QMetaType::QString));
        QCOMPARE(type(map[QStringLiteral("countdown")]), int(QMetaType::LongLong));
        QCOMPARE(map[QStringLiteral("countdown")].toLongLong(), Q_INT64_C(1893456000000));
        QCOMPARE(type(map[QStringLiteral("countup")]), int(QMetaType::LongLong));
        QCOMPARE(map[QStringLiteral("countup")].toLongLong(), Q_INT64_C(6));
        QCOMPARE(type(map[QStringLiteral("progress")]), int(QMetaType::Double));
        QCOMPARE(type(map[QStringLiteral("relevance")]), int(QMetaType::Double));
        QCOMPARE(type(map[QStringLiteral("sticky")]), int(QMetaType::Bool));

        const QVariantMap trailing = map[QStringLiteral("trailing")].toMap();
        QCOMPARE(type(trailing[QStringLiteral("value")]), int(QMetaType::QString));
        QCOMPARE(type(map[QStringLiteral("minimal")].toMap()[QStringLiteral("value")]), int(QMetaType::Double));
        QCOMPARE(type(map[QStringLiteral("leading")].toMap()[QStringLiteral("value")]), int(QMetaType::LongLong));

        const QVariantMap expanded = map[QStringLiteral("expanded")].toMap();
        QCOMPARE(type(expanded[QStringLiteral("center")]), qMetaTypeId<QList<QVariantMap>>());
        const QList<QVariantMap> center = expanded[QStringLiteral("center")].value<QList<QVariantMap>>();
        QCOMPARE(center.size(), 2);
        QCOMPARE(type(center[1][QStringLiteral("value")]), int(QMetaType::Double));
        QCOMPARE(type(expanded[QStringLiteral("bottom")]), int(QMetaType::QVariantMap));

        QCOMPARE(type(map[QStringLiteral("actions")]), qMetaTypeId<QList<QVariantMap>>());
        const QList<QVariantMap> actions = map[QStringLiteral("actions")].value<QList<QVariantMap>>();
        QCOMPARE(type(actions[0][QStringLiteral("toggled")]), int(QMetaType::Bool));

        QCOMPARE(type(map[QStringLiteral("final")].toMap()[QStringLiteral("progress")]), int(QMetaType::Double));
        QCOMPARE(type(map[QStringLiteral("futureInt")]), int(QMetaType::LongLong));
        QCOMPARE(type(map[QStringLiteral("futureFloat")]), int(QMetaType::Double));
        QCOMPARE(type(map[QStringLiteral("futureList")]), int(QMetaType::QStringList));
        QCOMPARE(type(map[QStringLiteral("futureObjects")]), qMetaTypeId<QList<QVariantMap>>());
        QCOMPARE(type(map[QStringLiteral("futureMixed")]), int(QMetaType::QVariantList));
    }

    void jsonNull()
    {
        QVariantMap map;
        QString error;
        QVERIFY(!jsonToActivity(QJsonDocument::fromJson(R"({"trailing": {"type": "text", "value": null}})").object(),
                                &map, &error));
        QVERIFY2(error.contains(QStringLiteral("trailing.value")), qPrintable(error));
    }

    void output()
    {
        const QVariantMap state = {{QStringLiteral("count"), 2u},
                                   {QStringLiteral("view"), QStringLiteral("minimal")},
                                   {QStringLiteral("secondary"), QStringList{QStringLiteral("b"), QStringLiteral("c")}},
                                   {QStringLiteral("primary"), QStringLiteral("a")},
                                   {QStringLiteral("zzz"), true},
                                   {QStringLiteral("expanded"), false}};
        QCOMPARE(stateLine(state), QStringLiteral("state view=minimal primary=a secondary=b,c expanded=false count=2 zzz=true"));
        QCOMPARE(keyValueLines({{QStringLiteral("b"), 1.5}, {QStringLiteral("a"), QStringLiteral("x")}}, {}),
                 QStringLiteral("a=x\nb=1.5\n"));
        const QString table = activityTable({{{QStringLiteral("id"), QStringLiteral("one")},
                                              {QStringLiteral("state"), QStringLiteral("active")},
                                              {QStringLiteral("kind"), QStringLiteral("progress")},
                                              {QStringLiteral("priority"), QStringLiteral("normal")},
                                              {QStringLiteral("progress"), 0.4},
                                              {QStringLiteral("title"), QStringLiteral("Copying")}}});
        QVERIFY(table.startsWith(QStringLiteral("ID ")));
        QVERIFY(table.contains(QStringLiteral("40%")));
        QVERIFY(table.contains(QStringLiteral("Copying")));
        QCOMPARE(activityTable({}), QString());
        const QJsonValue json = toJson(QVariantMap{{QStringLiteral("n"), qlonglong(1893456000000)},
                                                   {QStringLiteral("l"), QStringList{QStringLiteral("x")}}});
        QCOMPARE(json.toObject().value(QStringLiteral("n")).toInteger(), Q_INT64_C(1893456000000));
        QCOMPARE(json.toObject().value(QStringLiteral("l")).toArray().size(), 1);
    }

    void tokenStore()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        qputenv("XDG_STATE_HOME", tmp.path().toLocal8Bit());
        TokenStore store;
        QCOMPARE(store.directory(), tmp.path() + QStringLiteral("/eyot/ctl"));

        const QString token = TokenStore::generate();
        QCOMPARE(token.size(), 43);
        QVERIFY(QRegularExpression(QStringLiteral("^[A-Za-z0-9_-]{43}$")).match(token).hasMatch());
        QVERIFY(TokenStore::generate() != token);

        QString error;
        QVERIFY2(store.save(QStringLiteral("my.build"), token, &error), qPrintable(error));
        QCOMPARE(store.load(QStringLiteral("my.build")), token);
        struct stat st;
        QCOMPARE(::stat(QFile::encodeName(store.directory()).constData(), &st), 0);
        QCOMPARE(int(st.st_mode & 0777), 0700);
        QCOMPARE(::stat(QFile::encodeName(store.directory() + QStringLiteral("/my.build")).constData(), &st), 0);
        QCOMPARE(int(st.st_mode & 0777), 0600);
        QCOMPARE(::stat(QFile::encodeName(QFileInfo(store.directory()).path()).constData(), &st), 0);
        QCOMPARE(int(st.st_mode & 0777), 0700);

        // Ids starting with '.' never become "." / ".." or hidden files.
        QVERIFY(store.save(QStringLiteral(".."), token, &error));
        QVERIFY(store.save(QStringLiteral(".hidden"), token, &error));
        QVERIFY(QFile::exists(store.directory() + QStringLiteral("/_..")));
        QCOMPARE(store.load(QStringLiteral("..")), token);
        QStringList ids = store.ids();
        ids.sort();
        QCOMPARE(ids, QStringList({QStringLiteral(".."), QStringLiteral(".hidden"), QStringLiteral("my.build")}));

        store.remove(QStringLiteral("my.build"));
        QCOMPARE(store.load(QStringLiteral("my.build")), QString());
        QVERIFY(!store.save(QStringLiteral("bad/id"), token, &error));

        // A corrupt file is no token.
        QFile corrupt(store.directory() + QStringLiteral("/bad.one"));
        QVERIFY(corrupt.open(QIODevice::WriteOnly));
        corrupt.write("x\n");
        corrupt.close();
        QCOMPARE(store.load(QStringLiteral("bad.one")), QString());

        // Garbage collection removes tokens older than the longest lifetime.
        QVERIFY(store.save(QStringLiteral("old.one"), token, &error));
        QFile old(store.directory() + QStringLiteral("/old.one"));
        QVERIFY(old.open(QIODevice::ReadWrite));
        QVERIFY(old.setFileTime(QDateTime::currentDateTime().addSecs(-9 * 3600), QFileDevice::FileModificationTime));
        old.close();
        store.collectGarbage();
        QVERIFY(!QFile::exists(store.directory() + QStringLiteral("/old.one")));
        QCOMPARE(store.load(QStringLiteral("..")), token);

        // A world-readable directory is made private again.
        QVERIFY(::chmod(QFile::encodeName(store.directory()).constData(), 0755) == 0);
        QVERIFY(store.save(QStringLiteral("again"), token, &error));
        QCOMPARE(::stat(QFile::encodeName(store.directory()).constData(), &st), 0);
        QCOMPARE(int(st.st_mode & 0777), 0700);
    }
};

QTEST_GUILESS_MAIN(TstEyotctl)
#include "tst_eyotctl.moc"
