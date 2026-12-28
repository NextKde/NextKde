import assert from "node:assert/strict";
import { fromPath } from "./FileUrl.mjs";

for (const path of ["/Pictures/cat.jpg", "/Pictures/wall #1.jpg", "/Pictures/what?.png",
    "/Pictures/50%.jpg", "/Pictures/50%20.jpg", "/Pictures/猫 2.jpg", "/a#b/c%23.png"]) {
    const url = new URL(fromPath(path));
    assert.equal(url.protocol, "file:");
    assert.equal(url.search + url.hash, "", path);
    assert.equal(decodeURIComponent(url.pathname), path);
}
// Qt prints a URL with these decoded. The wallpaper compares such strings.
assert.equal(fromPath("/Pictures/猫 2.jpg"), "file:///Pictures/猫 2.jpg");
for (const value of ["", "file:///Pictures/wall%20%231.jpg", "image://icon/folder", "theme:starfield"])
    assert.equal(fromPath(value), value);
assert.equal(fromPath(undefined), "");

console.log("File URLs: every file name survives the way to an image source");
