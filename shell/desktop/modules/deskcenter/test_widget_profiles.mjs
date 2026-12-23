import assert from 'node:assert/strict';
import { gridMetrics, normalizedOrder, normalizedScale, packWidgets, spanFor } from './WidgetLayout.mjs';

const reference = (3072 - 106) / 10;
const insets = { left: 20, right: 20, top: 56, bottom: 96 };
const main = gridMetrics(reference, 0.5, 3072, 1728, insets, 10);
const portrait = gridMetrics(reference, 0.5, 1080, 1920, insets, 10);
assert.equal(main.cellSize, 148.3);
assert.equal(portrait.cellSize, main.cellSize, 'portrait preserves readable logical size');
assert.equal(main.gap, 5);
assert.equal(main.columns, 10);
assert.equal(portrait.columns, 5);
const full = gridMetrics(reference, 1, 3072, 1728, insets, 10);
for (const span of [1, 2, 3])
    assert.equal(span * main.cellSize + (span - 1) * main.gap,
        (span * full.cellSize + (span - 1) * full.gap) * 0.5, 'native card dimensions exactly halved');

const defaults = ['clock','weather','calendar','todo','system','activity','music'];
assert.deepEqual(normalizedOrder(['music','music','removed','clock'], defaults),
    ['music','clock','weather','calendar','todo','system','activity']);
assert.equal(normalizedScale('invalid'), 0.5);
assert.equal(normalizedScale(0.1), 0.5);
assert.equal(normalizedScale(2), 1);

function definitions(sizes) {
    return ['clock','calendar','music','weather','system'].map((id, index) => {
        const [columns,rows] = spanFor(id, sizes[id] || (['weather','system'].includes(id) ? 'medium' : 'small'));
        return { id,columns,rows,priority:100-index };
    });
}
function checkBounds(grid, definitions, positions = {}) {
    const placed = packWidgets(definitions, grid.columns, grid.rows, positions);
    const used = new Set();
    for (const item of placed) {
        assert.ok(item.column >= 0 && item.row >= 0);
        assert.ok(item.column + item.columns <= grid.columns);
        assert.ok(item.row + item.rows <= grid.rows);
        for (let y=item.row; y<item.row+item.rows; y++)
            for (let x=item.column; x<item.column+item.columns; x++) {
                const key=`${x}:${y}`;
                assert.ok(!used.has(key), 'no overlapping native cards');
                used.add(key);
            }
        const right = insets.left + item.column * (grid.cellSize + grid.gap)
            + item.columns * grid.cellSize + (item.columns - 1) * grid.gap;
        assert.ok(right <= grid.availableWidth + insets.left, 'card stays in its output');
    }
    return placed;
}
for (const scale of [0.5,0.75,1]) {
    for (const [width,height] of [[3072,1728],[1080,1920],[1536,960],[640,480]]) {
        const grid = gridMetrics(reference, scale, width, height, insets, 10);
        for (const size of ['small','medium','large']) {
            const placed = checkBounds(grid, definitions({weather:size,system:size}),
                {weather:{x:1,y:1},system:{x:0.7,y:0.7}});
            if (scale === 0.5 && width >= 1080 && height >= 1728)
                assert.equal(placed.length,5,'all selected widgets fit landscape and portrait screens');
        }
    }
}
const primaryCards = checkBounds(main, definitions({}));
assert.equal(primaryCards.find(item=>item.id==='weather').row, 0);
assert.equal(primaryCards.find(item=>item.id==='system').row, 0);
const portraitCards = checkBounds(portrait, definitions({}));
assert.notEqual(portraitCards.find(item=>item.id==='weather').row,
    portraitCards.find(item=>item.id==='system').row, 'wide cards stack on portrait');
const manual = packWidgets(definitions({}), main.columns, main.rows, {system:{x:0,y:0}});
assert.equal(manual.find(item=>item.id==='system').column, 0, 'drag reserves its saved slot before reflowing neighbours');
assert.equal(manual.find(item=>item.id==='system').row, 0);
assert.notEqual(manual.find(item=>item.id==='clock').column, 0, 'unpinned neighbour reflows');
const saved = {weather:{x:0.9,y:0.8}};
const serialized = JSON.stringify(saved);
checkBounds(main, definitions({}), saved);
checkBounds(portrait, definitions({}), saved);
assert.equal(JSON.stringify(saved), serialized,'reflow never rewrites normalized saved geometry');
console.log('Native widget profiles: exact 50%, portrait/mixed-DPI bounds, expansion, order migration and saved geometry passed.');
