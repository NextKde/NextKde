// KWin script: minimize the marker window and print the stacking order so the
// test can verify the effect's top-to-bottom order against KWin itself.
const windows = workspace.stackingOrder;
const order = windows.map(w => w.caption + '|' + w.internalId);
print('STACKING_ORDER ' + JSON.stringify(order));
windows.forEach(w => {
    if (w.caption === 'farewell-minimized') {
        w.minimized = true;
    }
});
print('MINIMIZED_DONE');
