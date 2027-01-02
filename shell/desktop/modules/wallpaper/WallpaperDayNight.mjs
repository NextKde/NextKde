// Which of the two pictures of the day and night schedule is due.

// "HH:MM" as minutes since midnight, or -1.
export function minutesOf(text) {
    const match = /^([01][0-9]|2[0-3]):([0-5][0-9])$/.exec(String(text))
    return match ? Number(match[1]) * 60 + Number(match[2]) : -1
}

// Both times are valid and leave room for a day and a night.
export function validTimes(dayStart, nightStart) {
    const day = minutesOf(dayStart)
    const night = minutesOf(nightStart)
    return day >= 0 && night >= 0 && day !== night
}

// The day may also run past midnight, for example from 18:00 to 06:00.
export function isDay(minutes, dayStart, nightStart) {
    const day = minutesOf(dayStart)
    const night = minutesOf(nightStart)
    return day < night ? minutes >= day && minutes < night
        : minutes >= day || minutes < night
}
