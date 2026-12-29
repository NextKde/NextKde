// When a fixture quits, Quickshell destroys singletons before the delegates
// that read them, and Qt reports the bindings in between as "Unable to assign
// [undefined]". Those say nothing about the component. Drop them after the
// fixture's verdict only: the same warning before it still fails the test, and
// so does every other error at any time. Log lines may carry colour codes.
export function withoutTeardownWarnings(output, verdict) {
    const end = output.indexOf(verdict);
    if (end < 0)
        return output;
    return output.slice(0, end) + output.slice(end)
        .replace(/^.*WARN.* scene.*: Unable to assign \[undefined\] to .+(?:\r?\n|$)/gm, "");
}
