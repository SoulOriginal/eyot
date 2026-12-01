// SPDX-License-Identifier: GPL-3.0-or-later
//
// Applies the operations planned by the pure activity-source modules (jobs.mjs, privacy.mjs)
// to an EyotSource: {op: "show"|"update", localId, props}, {op: "end", localId, options},
// {op: "flash", props}. Returns the results in order.

export function apply(source, ops) {
    const results = [];
    for (let i = 0; i < (ops || []).length; i++) {
        const o = ops[i];
        if (o.op === "show") results.push(source.show(o.localId, o.props));
        else if (o.op === "update") results.push(source.update(o.localId, o.props));
        else if (o.op === "end") results.push(source.end(o.localId, o.options || {}));
        else if (o.op === "flash") results.push(source.flash(o.props));
        else results.push(null);
    }
    return results;
}

// "eyot.<sourceId>.<localId>" → localId ("" if the id is not the source's).
export function localIdOf(sourceId, id) {
    const prefix = "eyot." + sourceId + ".";
    return String(id).indexOf(prefix) === 0 ? String(id).substring(prefix.length) : "";
}
