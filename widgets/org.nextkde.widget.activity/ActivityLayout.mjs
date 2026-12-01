// Shared layout math for the 2x1 and 2x2 activity views. Both cards have a
// different amount of space for their app lists, but the same fitting rules.

export function visibleRowCount(height, minRowHeight, rowSpacing, bottomGap, maxRows) {
    const usableHeight = Number(height) - Number(bottomGap);
    const stride = Number(minRowHeight) + Number(rowSpacing);
    if (!(usableHeight >= 0) || !(stride > 0))
        return 0;
    return Math.max(0, Math.min(Number(maxRows),
        Math.floor((usableHeight + Number(rowSpacing)) / stride)));
}

export function rowHeight(height, count, minRowHeight, maxRowHeight, rowSpacing, bottomGap) {
    const rows = Math.max(0, Math.floor(Number(count) || 0));
    if (rows === 0)
        return 0;
    const fitted = (Number(height) - Number(bottomGap)
        - Math.max(0, rows - 1) * Number(rowSpacing)) / rows;
    return Math.min(Number(maxRowHeight), Math.max(Number(minRowHeight), fitted));
}
