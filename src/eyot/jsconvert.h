// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJSValue>
#include <QVariant>

class QJSEngine;

namespace Eyot {

// Builds plain JavaScript values (objects, arrays, numbers, strings,
// booleans) from a demarshalled QVariant tree, as the pure logic modules
// expect. Object paths and signatures from strict API payloads
// become {"$dbusType": "o"|"g", "value": ...} objects, so a validator that
// expects a string rejects them instead of silently accepting a path.
QJSValue toJs(QJSEngine *engine, const QVariant &value);

} // namespace Eyot
