import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import * as DayNight from "./WallpaperDayNight.mjs";

const { isDay, minutesOf, validTimes } = DayNight;

assert.equal(minutesOf("00:00"), 0);
assert.equal(minutesOf("23:59"), 23 * 60 + 59);
for (const text of ["", "7:00", "24:00", "12:60", "12:00:00", "noon", undefined])
    assert.equal(minutesOf(text), -1, `${text} is not a time`);
assert.equal(validTimes("07:00", "19:00"), true);
assert.equal(validTimes("07:00", "07:00"), false);
assert.equal(validTimes("07:00", ""), false);

const at = (time, day, night) => isDay(minutesOf(time), day, night);
assert.equal(at("06:59", "07:00", "19:00"), false);
assert.equal(at("07:00", "07:00", "19:00"), true);
assert.equal(at("18:59", "07:00", "19:00"), true);
assert.equal(at("19:00", "07:00", "19:00"), false);
assert.equal(at("00:00", "07:00", "19:00"), false);
// A day that runs past midnight.
assert.equal(at("23:00", "10:00", "02:00"), true);
assert.equal(at("01:59", "10:00", "02:00"), true);
assert.equal(at("02:00", "10:00", "02:00"), false);
assert.equal(at("09:59", "10:00", "02:00"), false);

// The service functions, with the clock and the desktop replaced.
const source = readFileSync(new URL("./WallpaperService.qml", import.meta.url), "utf8");
const part = (from, to) => {
    const start = source.indexOf(from);
    const end = source.indexOf(to, start);
    assert.ok(start >= 0 && end > start, `${from} not found`);
    return source.slice(start, end);
};
const functions = part("    function setDayNight(", "    property SystemClock dayNightClock:")
    + part("    function reportImageFailed(", "    property Timer slideshowTimer:");

let now = new Date(2026, 0, 5, 12, 0);
class FakeDate extends Date {
    constructor(...args) { super(...(args.length ? args : [now.getTime()])); }
    static now() { return now.getTime(); }
}
const chosen = [];
const config = {
    mode: "theme", image: "/wallpapers/old.jpg", takeoverEnabled: false,
    slideshowEnabled: true, libraryJson: "[]", dayNightEnabled: false,
    dayImage: "", nightImage: "", dayStart: "07:00", nightStart: "19:00",
    sync() {},
};
const context = vm.createContext({
    config, DayNight, Date: FakeDate, console,
    takeoverPending: false, library: [], slideshowImages: [], slideshowEnabled: false,
    get wallpaperUrl() { return config.image; },
    get dayNightActive() { return config.dayNightEnabled; },
    localPath: value => String(value).startsWith("/") ? String(value) : "",
    chooseImage(path, userSelected) {
        chosen.push({ path, userSelected });
        config.image = path;
        return true;
    },
});
vm.runInContext(functions, context);
const day = "/wallpapers/day.jpg";
const night = "/wallpapers/night.jpg";

assert.equal(context.setDayNight(true, day, "", "07:00", "19:00"), false,
    "one picture is not a schedule");
assert.equal(context.setDayNight(true, day, night, "07:00", "07:00"), false);
assert.equal(config.dayNightEnabled, false);
assert.equal(chosen.length, 0);

// Remembering the pictures without starting leaves the desktop alone.
assert.equal(context.setDayNight(false, day, "", "07:00", "19:00"), true);
assert.equal(config.dayImage, day);
assert.equal(config.mode, "theme");
assert.equal(config.slideshowEnabled, true);
assert.equal(chosen.length, 0);

assert.equal(context.setDayNight(true, day, night, "07:00", "19:00"), true);
assert.equal(config.mode, "image");
assert.equal(config.slideshowEnabled, false);
assert.equal(config.takeoverEnabled, true);
assert.deepEqual(chosen, [{ path: day, userSelected: false }],
    "the schedule must not count as a new choice, which would end it");

context.applyDayNight();
assert.equal(chosen.length, 1, "nothing to do until the evening");
// The tick may arrive a little early.
now = new Date(2026, 0, 5, 18, 59, 59, 990);
context.applyDayNight();
assert.equal(chosen.at(-1).path, night);
now = new Date(2026, 0, 6, 7, 0);
context.applyDayNight();
assert.equal(chosen.at(-1).path, day);
assert.equal(chosen.length, 3);

// A deleted picture ends the schedule and shows the one that is left.
context.reportImageFailed(day);
assert.equal(config.dayNightEnabled, false);
assert.equal(config.dayImage, "");
assert.equal(config.nightImage, night);
assert.equal(config.image, night);

console.log("wallpaper day and night: passed");
