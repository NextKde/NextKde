// Display names follow the key printed on a PC keyboard; persistence and
// KGlobalAccel keep Qt's PortableText "Meta" modifier. Win/Super are aliases,
// never separate bindings. This module is shared by Settings and the Shell.
const modifierNames = {
    meta: "Meta", win: "Meta", super: "Meta",
    ctrl: "Ctrl", control: "Ctrl", alt: "Alt", shift: "Shift"
};
const modifierOrder = ["Meta", "Ctrl", "Alt", "Shift"];
const keyNames = {
    space: "Space", tab: "Tab", backtab: "Backtab", backspace: "Backspace",
    return: "Return", enter: "Enter", ins: "Ins", insert: "Ins",
    del: "Del", delete: "Del", esc: "Esc", escape: "Esc",
    home: "Home", end: "End", left: "Left", up: "Up", right: "Right", down: "Down",
    pgup: "PgUp", pageup: "PgUp", pgdown: "PgDown", pagedown: "PgDown",
    print: "Print", pause: "Pause", menu: "Menu", capslock: "CapsLock",
    numlock: "NumLock", scrolllock: "ScrollLock"
};

export function normalize(raw) {
    const text = String(raw || "").trim();
    if (!text || text.includes(",")) return "";
    const parts = text.split("+").map(part => part.trim());
    const modifiers = new Set();
    let index = 0;
    while (index < parts.length - 1 && modifierNames[parts[index].toLowerCase()]) {
        modifiers.add(modifierNames[parts[index].toLowerCase()]);
        index++;
    }
    let key = parts.slice(index).join("+");
    if (!key || (key.includes("+") && key !== "+")
            || modifierNames[key.toLowerCase()]) return "";
    if (key.length === 1) key = key.toUpperCase();
    else if (/^f\d{1,2}$/i.test(key)) key = key.toUpperCase();
    else key = keyNames[key.toLowerCase()] || key;
    return modifierOrder.filter(modifier => modifiers.has(modifier)).concat(key).join("+");
}

export function display(raw) {
    return normalize(raw).replace(/^Meta(?=\+)/, "Win");
}

export function equivalent(left, right) {
    const combo = normalize(left);
    return combo !== "" && combo === normalize(right);
}
