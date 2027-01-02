// The URL of a local path, for Image.source and the like. A path is not a URL
// yet: "#" and "?" would end it, and "%20" would become a space, so the image
// is looked for under another name. Everything else may stay as it is, which
// keeps the URL equal to its own toString(). A value that is no absolute path,
// such as a URL or "", is returned unchanged.
export function fromPath(path) {
    const text = String(path ?? "");
    return text.startsWith("/")
        ? "file://" + text.replace(/[%?#]/g, encodeURIComponent) : text;
}
