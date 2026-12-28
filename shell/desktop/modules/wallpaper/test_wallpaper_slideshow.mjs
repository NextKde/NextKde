import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("./WallpaperService.qml", import.meta.url), "utf8");
const functions = source.slice(source.indexOf("    function setSlideshow("),
    source.indexOf("    property Timer slideshowTimer:"));
const selected = [];
let now = 1_800_000_000_000;
const config = {
    slideshowEnabled: false,
    slideshowIntervalMinutes: 15,
    slideshowChangedAt: 0,
    slideshowJson: "[]",
    takeoverEnabled: false,
    sync() {},
};
const context = vm.createContext({
    config,
    Date: { now: () => now },
    wallpaperUrl: "/wallpapers/other.jpg",
    slideshowImages: [],
    takeoverPending: false,
    localPath: value => String(value).startsWith("/") ? String(value) : "",
    chooseImage: (path, userSelected) => selected.push({ path, userSelected }),
});
vm.runInContext(functions, context);

assert.equal(context.setSlideshow(true, 15, '["/wallpapers/one.jpg"]'), false);
assert.equal(config.slideshowEnabled, false,
    "a single image must never start a repeating timer");
assert.equal(context.setSlideshow(true, 7,
    '["/wallpapers/one.jpg","/wallpapers/two.jpg"]'), false);

assert.equal(context.setSlideshow(true, 15, JSON.stringify([
    "/wallpapers/one.jpg", "/wallpapers/two.jpg", "/wallpapers/one.jpg",
])), true);
assert.equal(config.slideshowEnabled, true);
assert.equal(config.takeoverEnabled, true);
assert.deepEqual(JSON.parse(config.slideshowJson), [
    "/wallpapers/one.jpg", "/wallpapers/two.jpg",
]);
assert.deepEqual(selected.at(-1), {
    path: "/wallpapers/one.jpg", userSelected: false,
});

context.slideshowImages = JSON.parse(config.slideshowJson);
context.wallpaperUrl = "/wallpapers/one.jpg";
context.advanceSlideshow();
assert.deepEqual(selected.at(-1), {
    path: "/wallpapers/two.jpg", userSelected: false,
});

// The time between two pictures counts by the clock, also while the computer
// was off, asleep or the shell was restarted.
const minute = 60_000;
const day = 1440 * minute;
const changes = action => {
    const before = selected.length;
    action();
    return selected.length - before;
};
const playlist = config.slideshowJson;
context.wallpaperUrl = "/wallpapers/one.jpg";
context.setSlideshow(true, 1440, playlist);
now += day / 2;
assert.equal(changes(() => context.checkSlideshow()), 0, "half a day is too early");
// Picking other pictures must not put the next change off.
context.setSlideshow(true, 1440, playlist);
now += day / 2 - 5;
assert.equal(changes(() => context.checkSlideshow()), 1,
    "a daily change is due after a day, however often the shell started");
now += minute;
assert.equal(changes(() => context.checkSlideshow()), 0, "one change is enough");

context.setSlideshow(true, 1, playlist);
assert.equal(changes(() => context.checkSlideshow()), 0,
    "a new interval starts when it is chosen");
for (let i = 0; i < 3; i++) {
    now += minute - 20;
    assert.equal(changes(() => context.checkSlideshow()), 1,
        "every minute means every minute, also when the timer is a little early");
}
now -= day;
assert.equal(changes(() => context.checkSlideshow()), 1,
    "a clock that was set back must not stop the slideshow");
now += 20 * minute;
context.setSlideshow(false, 15, playlist);
now += day;
context.setSlideshow(true, 15, playlist);
assert.equal(changes(() => context.checkSlideshow()), 0,
    "the interval starts when the slideshow is switched on");

assert.equal(context.setSlideshow(false, 60, "[]"), true);
assert.equal(config.slideshowEnabled, false);
assert.equal(config.slideshowIntervalMinutes, 60);
assert.equal(context.setSlideshow(false, 60,
    '["/wallpapers/folder-a.jpg","/wallpapers/folder-b.jpg"]'), true);
assert.deepEqual(JSON.parse(config.slideshowJson),
    ['/wallpapers/folder-a.jpg', '/wallpapers/folder-b.jpg'],
    'selecting a folder while disabled must remember it for later');

console.log("wallpaper slideshow contracts: passed");
