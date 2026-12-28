// Result the selection lands on when it moves by one row in the grid view.
// It keeps its column. A short last row takes it on its last result, and
// leaving the grid at one end enters it again at the other, as in the list.
export function rowStep(index, direction, count, columns) {
    if (count <= 0)
        return 0;
    const column = index % columns;
    const lastRow = Math.floor((count - 1) / columns);
    const row = (Math.floor(index / columns) + direction + lastRow + 1) % (lastRow + 1);
    return Math.min(count - 1, row * columns + column);
}
