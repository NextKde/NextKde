// 0 keeps the original slot before GlobalMenu, 1 follows the entire status
// area. In between, the clock center is a fraction of the inset content width.
export function clockPosition(value) {
    return Number.isFinite(value) && value >= 0 && value <= 1 ? value : 0;
}

const systemGap = 8;
const itemGap = 12;
const menuGap = 18;
export const overflowWidth = 34; // GlobalMenu's overflow button and row spacing

// Measure once per size change. Neither the current position nor a drag
// preview can change the clock width or the bounds used for hit testing.
export function measure(width, systemWidth, naturalClockWidth, timeWidth, statusWidth) {
    const left = systemWidth + systemGap;
    const right = width - statusWidth;
    // Keep the overflow button accessible even if only part of the date fits.
    // Reserve the same space for applications with and without a global menu.
    const room = Math.max(0, right - left - itemGap);
    const withMenu = room - menuGap - overflowWidth;
    const clockWidth = Math.min(naturalClockWidth, withMenu >= timeWidth ? withMenu : room);
    return { width, left, right, clockWidth };
}

export function dropPosition({ width, left, right, clockWidth }, center) {
    // Use the unshifted status area, so previewing the far right cannot
    // change the boundary on the way back.
    if (center >= (width + right - clockWidth) / 2)
        return 1;
    const leftCenter = left + clockWidth / 2;
    if (center <= leftCenter + (overflowWidth + menuGap) / 2)
        return 0;
    if (Math.abs(center - width / 2) <= 8)
        return 0.5;
    return center / width;
}

export function layout({ width, left, right, clockWidth }, position) {
    const statusX = position === 1 ? right - clockWidth - itemGap : right;
    const menuX = position === 0 ? left + clockWidth + itemGap : left;
    let clockX = left;
    if (position === 1) {
        clockX = width - clockWidth;
    } else if (position > 0) {
        const first = menuX + overflowWidth + menuGap;
        const last = statusX - itemGap - clockWidth;
        clockX = Math.min(last, Math.max(first, position * width - clockWidth / 2));
    }
    const menuEnd = position > 0 && position < 1 ? clockX : statusX;
    const menuWidth = Math.max(0, Math.floor(menuEnd - menuX - menuGap));
    return { clockX, clockWidth, menuX, menuWidth, statusX };
}
