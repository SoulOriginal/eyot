// SPDX-License-Identifier: GPL-3.0-or-later
//
// The shipped translations are complete (docs/translations.md): every message of
// translations/eyot_<lang>.ts and translations/plasmoid/<lang>.po is translated, numerus messages
// have the language's number of forms, and placeholders (%1…%9, %n) and "·" separators are kept.
// Whether the files are behind the code is `tools/update-translations.sh --check`'s job.
// Needs QML_XHR_ALLOW_FILE_READ=1 (run.sh sets it).

import QtQuick
import QtTest

TestCase {
    name: "Translations"

    // language → plural forms (Qt's and gettext's count for the language)
    readonly property var languages: ({ ru: 3 })

    function read(path) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("../../" + path), false);
        xhr.send();
        return xhr.responseText;
    }

    function unescapeXml(s) {
        return s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, "\"")
                .replace(/&apos;/g, "'").replace(/&amp;/g, "&");
    }

    function markers(s) {
        return (s.match(/%[1-9n]/g) || []).sort().join(" ") + " | " + (s.split("·").length - 1);
    }

    function test_ts_complete() {
        for (const lang of Object.keys(languages)) {
            const text = read("translations/eyot_" + lang + ".ts");
            verify(text.indexOf("<TS ") >= 0, lang + ": file read");
            verify(text.indexOf("type=\"unfinished\"") < 0, lang + ": unfinished messages");
            verify(text.indexOf("type=\"vanished\"") < 0 && text.indexOf("type=\"obsolete\"") < 0, lang + ": obsolete messages");
            const re = /<message( numerus="yes")?>\s*<source>([\s\S]*?)<\/source>[\s\S]*?<translation>([\s\S]*?)<\/translation>\s*<\/message>/g;
            let m;
            let count = 0;
            while ((m = re.exec(text)) !== null) {
                count++;
                const source = unescapeXml(m[2]);
                const forms = m[1] ? (m[3].match(/<numerusform>[\s\S]*?<\/numerusform>/g) || [])
                                         .map(f => unescapeXml(f.replace(/<\/?numerusform>/g, "")))
                                   : [unescapeXml(m[3])];
                if (m[1])
                    compare(forms.length, languages[lang], lang + ": forms of " + source);
                for (const f of forms) {
                    verify(f.trim() !== "", lang + ": empty translation of " + source);
                    compare(markers(f), markers(source), lang + ": placeholders or separators of " + source);
                }
            }
            verify(count > 500, lang + ": " + count + " messages");
            compare((text.match(/<message[ >]/g) || []).length, count, lang + ": every message parsed");
        }
    }

    function test_po_complete() {
        for (const lang of Object.keys(languages)) {
            const text = read("translations/plasmoid/" + lang + ".po");
            verify(text.indexOf("Plural-Forms: nplurals=" + languages[lang] + ";") >= 0, lang + ": plural forms");
            verify(text.indexOf("charset=UTF-8") >= 0, lang + ": charset");
            const entries = text.split(/\n\s*\n/).filter(e => /^msgid "[^"]/m.test(e));
            verify(entries.length > 5, lang + ": " + entries.length + " entries");
            for (const e of entries) {
                verify(!/^#,.*fuzzy/m.test(e), lang + ": fuzzy entry " + e);
                const join = re => (e.match(re) || [""])[0].replace(/^msg\w+(\[\d\])? /, "").split("\n")
                                        .map(l => l.replace(/^"|"$/g, "")).join("");
                const id = join(/^msgid "[\s\S]*?(?=\nmsg)/m);
                const str = join(/^msgstr "[\s\S]*$/m);
                verify(str !== "", lang + ": untranslated " + id);
                compare(markers(str), markers(id), lang + ": placeholders of " + id);
            }
        }
    }
}
