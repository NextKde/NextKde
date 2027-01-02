import assert from "node:assert/strict";
process.env.TZ = "Asia/Shanghai";
const { eventsOfDay } = await import("./PimEvents.mjs");

// Written like the calendar application does.
const events = [
    { id: "review", title: "Review", start: "2026-12-28T16:30:00.000+08:00", end: "2026-12-28T17:00:00.000+08:00", allDay: false },
    { id: "call", title: "Call", start: "2026-12-28T01:15:00.000Z", end: "2026-12-28T02:00:00.000Z", allDay: false },
    { id: "trip", title: "Trip", start: "2026-12-27T00:00:00.000+08:00", end: "2026-12-30T00:00:00.000+08:00", allDay: true },
    { id: "night", title: "Night train", start: "2026-12-28T22:00:00.000+08:00", end: "2026-12-29T06:00:00.000+08:00", allDay: false },
    { id: "fair", title: "Fair", start: "2026-12-27T09:00:00.000+08:00", end: "2026-12-29T18:00:00.000+08:00", allDay: false },
    { id: "birthday", title: "Birthday", start: "2026-12-29T00:00:00.000+08:00", end: "2026-12-30T00:00:00.000+08:00", allDay: true },
    { id: "holiday", title: "Holiday", start: "2026-12-28T00:00:00.000-08:00", end: "2026-12-28T00:00:00.000-08:00", allDay: true },
    { id: "late", title: "Late call", start: "2026-12-28T17:00:00.000Z", end: "2026-12-28T18:00:00.000Z", allDay: false },
    { id: "broken", title: "Broken", start: "soon" },
    { id: "bare", title: "No end", start: "2026-12-28T12:00:00" },
];
const on = (day, limit = 20) => eventsOfDay(events, day, limit).map(event => [event.id, event.time]);

assert.deepEqual(on("2026-12-28"), [
    ["trip", ""], ["fair", ""], ["holiday", ""], ["call", "09:15"],
    ["bare", "12:00"], ["review", "16:30"], ["night", "22:00"],
], "running and all-day events come first, then the rest in order");
assert.deepEqual(on("2026-12-27"), [["trip", ""], ["fair", "09:00"]]);
assert.deepEqual(on("2026-12-29"), [["trip", ""], ["birthday", ""], ["late", "01:00"]],
    "the day an event ends on does not count, a time in UTC counts in local time");
assert.deepEqual(on("2026-12-30"), []);

// A card with room for one event must get the first one, not the one that
// happens to be written first.
assert.deepEqual(eventsOfDay(events.slice(0, 2), "2026-12-28", 1).map(event => event.id), ["call"]);
assert.equal(eventsOfDay(events, "2026-12-28", 20)[3].title, "Call", "the other fields stay");
assert.equal("time" in events[0], false, "the shared data is not changed");
console.log("pim events: day, order and local time passed");
