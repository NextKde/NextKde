// The text on the input method button.
//
// Fcitx labels a keyboard layout with its language ("en", "pt"), an engine with
// one character ("拼", "あ", "한"), and the Latin mode of Rime with "A".

const ENGLISH = /^(en|a|abc)$/i;

export function displayLabel(label, name, language) {
    const text = String(label ?? "").trim() || "中";
    const chinese = String(language ?? "").toLowerCase().startsWith("zh");
    // In Chinese this is the familiar pair 中 and 英.
    if (text === "英")
        return chinese ? "英" : "EN";
    if (chinese && ENGLISH.test(text))
        return "英";
    if (/^[\x20-\x7e]+$/.test(text))
        return text.slice(0, 3).toUpperCase();
    // Rime takes the first character of the schema, which says little.
    if (text.includes("中") || String(name ?? "").startsWith("中州"))
        return "中";
    return Array.from(text)[0];
}
