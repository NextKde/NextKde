export const sizeOrder = ["small", "medium", "large"];

const variants = {
    clock: { small: [1, 1], medium: [2, 1], large: [2, 2] },
    weather: { small: [2, 1], medium: [3, 1], large: [3, 2] },
    calendar: { small: [1, 1], medium: [2, 1], large: [2, 2] },
    todo: { small: [1, 1], medium: [2, 1], large: [2, 2] },
    system: { small: [1, 1], medium: [2, 1], large: [2, 2] },
    activity: { small: [1, 1], medium: [2, 1], large: [2, 2] },
    music: { small: [1, 1], medium: [2, 1], large: [2, 2] },
};

export function normalizedSize(size) {
    return sizeOrder.includes(String(size)) ? String(size) : "medium";
}

export function normalizedScale(value) {
    const number = Number(value);
    return Number.isFinite(number) ? Math.max(0.5, Math.min(1, number)) : 0.5;
}

export function normalizedOrder(stored, defaults) {
    const result = [];
    for (const raw of Array.isArray(stored) ? stored : []) {
        const id = String(raw);
        if (defaults.includes(id) && !result.includes(id)) result.push(id);
    }
    for (const id of defaults) if (!result.includes(id)) result.push(id);
    return result;
}

export function spanFor(widgetId, size) {
    const pair = variants[String(widgetId)]?.[normalizedSize(size)] ?? [1, 1];
    return [pair[0], pair[1]];
}

// Screen dimensions and insets are logical coordinates. One persisted main
// screen cell keeps portrait and mixed-DPI outputs at the same readable size.
export function gridMetrics(referenceCell, scale, width, height, insets, baseGap) {
    const density = normalizedScale(scale);
    const gap = Math.max(0, Number(baseGap) || 0) * density;
    const availableWidth = Math.max(0, width - insets.left - insets.right);
    const availableHeight = Math.max(0, height - insets.top - insets.bottom);
    const fileReserve = availableWidth >= 720 ? 160 : 0;
    const widgetWidth = Math.max(1, availableWidth - fileReserve);
    const preferredCell = Math.max(1, Number(referenceCell) || 296.6) * density;
    // Allow four cells for expanded cards; exceptionally narrow screens
    // may compress geometry, but never derive a tiny cell from width / 20.
    const cellSize = Math.max(1, Math.min(preferredCell, (widgetWidth - gap * 3) / 4));
    const columns = Math.max(1, Math.min(10,
        Math.floor((widgetWidth + gap) / (cellSize + gap))));
    const rows = Math.max(0, Math.floor((availableHeight + gap) / (cellSize + gap)));
    return { cellSize, gap, columns, rows, availableWidth, availableHeight };
}

// Manual positions are normalized to the usable grid, not absolute pixels.
// A rotation/hotplug only changes their display projection. Colliding or
// displaced cards reflow to free slots without destroying the saved position.
export function packWidgets(definitions, columnCount, rowCount, positions = {}) {
    const columns = Math.max(0, Math.floor(columnCount));
    const rows = Math.max(0, Math.floor(rowCount));
    if (!columns || !rows) return [];
    const sorted = definitions.map((widget, index) => ({ widget, index }))
        .sort((left, right) => (Number(right.widget.priority) || 0)
            - (Number(left.widget.priority) || 0) || left.index - right.index);
    const occupied = Array.from({ length: rows }, () => Array(columns).fill(false));
    const result = [];
    function fits(column, row, widget) {
        if (column < 0 || row < 0 || column + widget.columns > columns
                || row + widget.rows > rows) return false;
        for (let y = row; y < row + widget.rows; y++)
            for (let x = column; x < column + widget.columns; x++)
                if (occupied[y][x]) return false;
        return true;
    }
    function place(column, row, widget) {
        for (let y = row; y < row + widget.rows; y++)
            for (let x = column; x < column + widget.columns; x++) occupied[y][x] = true;
        result.push({ id: widget.id, column, row, columns: widget.columns, rows: widget.rows });
    }
    const pending = [];
    for (const entry of sorted) {
        const source = entry.widget;
        const widget = Object.assign({}, source, { columns: Math.max(1, Math.min(columns, Math.floor(source.columns))),
            rows: Math.max(1, Math.min(rows, Math.floor(source.rows))) });
        const position = positions[widget.id];
        if (position && Number.isFinite(position.x) && Number.isFinite(position.y)) {
            const column = Math.round(Math.max(0, Math.min(1, position.x)) * (columns - widget.columns));
            const row = Math.round(Math.max(0, Math.min(1, position.y)) * (rows - widget.rows));
            if (fits(column, row, widget)) {
                place(column, row, widget);
                continue;
            }
        }
        pending.push(widget);
    }
    // Reserve valid manual positions first, then reflow their neighbours.
    for (const widget of pending) {
        let placed = false;
        const firstRow = widget.row ?? 0;
        const lastRow = widget.row ?? (rows - widget.rows);
        const firstColumn = widget.column ?? 0;
        const lastColumn = widget.column ?? (columns - widget.columns);
        for (let row = firstRow; row <= lastRow && !placed; row++) {
            for (let column = firstColumn; column <= lastColumn && !placed; column++) {
                if (fits(column, row, widget)) {
                    place(column, row, widget);
                    placed = true;
                }
            }
        }
    }
    const order = new Map(sorted.map((entry, index) => [entry.widget.id, index]));
    return result.sort((left, right) => order.get(left.id) - order.get(right.id));
}
