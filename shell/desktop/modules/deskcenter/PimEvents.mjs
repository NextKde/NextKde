// The calendar application writes the events of the coming days in no fixed
// order, with ISO times in the time zone of each event.

// An all-day event is about a date, which must not move with the time zone.
function parse(text, allDay) {
    const value = String(text ?? "");
    const date = new Date(allDay ? value.slice(0, 10) + "T00:00:00" : value);
    return Number.isNaN(date.getTime()) ? null : date;
}

function pad(number) {
    return String(number).padStart(2, "0");
}

function dayOf(date) {
    return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate());
}

// Compare snapshot strings directly so ties do not depend on the UI locale.
function compareText(a, b) {
    return a < b ? -1 : a > b ? 1 : 0;
}

// The events on `day` ("YYYY-MM-DD"), earliest first. `time` is the local start
// time, or empty for one that lasts all day or began on an earlier day.
export function eventsOfDay(events, day, limit) {
    const found = [];
    for (const event of events) {
        const allDay = event?.allDay === true;
        const start = parse(event?.start, allDay);
        if (!start)
            continue;
        const startDay = dayOf(start);
        const end = parse(event.end, allDay) ?? start;
        // Same rule as in the calendar application: the day an event ends on
        // does not count, unless it starts there too.
        if (startDay !== day && !(startDay < day && day < dayOf(end)))
            continue;
        const time = allDay || startDay !== day ? ""
            : pad(start.getHours()) + ":" + pad(start.getMinutes());
        found.push({ start: start.getTime(), event: Object.assign({}, event, { time }) });
    }
    found.sort((a, b) => a.start - b.start
        || compareText(a.event.id ?? "", b.event.id ?? "")
        || compareText(a.event.title ?? "", b.event.title ?? ""));
    return found.slice(0, limit).map(item => item.event);
}
