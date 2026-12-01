// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QList>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantMap>

namespace Eyot::DBusTyping {

// Registers the container types used in replies and signals (aa{sv}).
void registerTypes();

// Values coming back from JavaScript carry only "number", "string", "bool",
// "array" and "object". These functions give them their canonical D-Bus types
// (api.md, "The activity dictionary"): created/updated/countdown/countup as x, counts as u, slot and
// action lists as aa{sv}, other numbers as d. Keys that must never leave the
// host (token, owner, alert, internal "_" or "$" keys) are dropped.
QVariantMap activityToDBus(const QVariantMap &activity);
QVariantMap stateToDBus(const QVariantMap &state);

// Bridge marshalling: converts a JavaScript value to the D-Bus type of one
// complete type signature. Supported: the basic types except h, v (with the
// inner type guessed unless the value already is a QDBusVariant), as, ao, ay,
// av and a{sv}. Returns false with a message otherwise.
bool toDBus(const QVariant &value, const QString &signature, QVariant *out, QString *error);

// A variant whose inner value has the given type (for Properties.Set).
bool toDBusVariant(const QVariant &value, const QString &innerSignature, QVariant *out, QString *error);

// Splits a signature into complete types; *ok is false if it is malformed.
QStringList splitSignature(const QString &signature, bool *ok);

} // namespace Eyot::DBusTyping
