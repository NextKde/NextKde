import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import * as MenuIdentity from './AppMenuIdentity.mjs';

const item = (id, label, extra = {}) => ({ id, label, enabled: true, hasChildren: true, ...extra });
const previous = [item(1, 'File'), item(2, 'Edit')];
assert.equal(MenuIdentity.resolve(previous, 1, [item(9, 'Help'), item(11, 'File'), item(12, 'Edit')]), 2);
assert.equal(MenuIdentity.resolve(previous, 1, [item(2, 'Help'), item(12, 'Edit')]), 1);
assert.equal(MenuIdentity.resolve(previous, 1, []), -1);
assert.equal(MenuIdentity.resolve(previous, 1, [item(2, 'Help')]), -1);
assert.equal(MenuIdentity.resolve(previous, 1, [item(3, 'Edit'), item(4, 'Edit')]), -1);
assert.equal(MenuIdentity.resolve([item(1, 'Edit'), item(2, 'Edit')], 1, [item(3, 'Edit')]), -1);
assert.equal(MenuIdentity.resolve(previous, 1, [item(3, 'Edit', { hasChildren: false })]), -1);

// Execute the production opening functions with a controllable transport and
// deferred delegate recreation; no duplicate implementation of the flow.
const qml = readFileSync(new URL('./GlobalMenu.qml', import.meta.url), 'utf8');
const functions = qml.slice(qml.indexOf('    function freshRoot('), qml.indexOf('    onMaximumWidthChanged:'));
function harness() {
    const requests = [], deferred = [], presented = [];
    const state = { items: previous, _openingSerial: 0, visibleCount: 2,
        service: 'app', path: '/menu', popupRootId: 0, activeOpeningId: 0,
        MenuIdentity, menuPopup: { visible: false, hide() {} },
        menuItems: { itemAt: index => ({ index }) }, overflowButton: { overflow: true },
        Qt: { callLater: fn => deferred.push(fn) },
        AppMenuService: { requestLayout: (id, callback, depth, prepare) => requests.push({ id, callback, prepare, layout: true }) },
        PlatformClient: { request: (op, payload, callback) => requests.push({ op, payload, callback }) },
        updateVisibleCount() {}, hydrate: (children, depth, done) => done(children),
        presentMenu: (...args) => presented.push(args) };
    Object.defineProperty(state.AppMenuService, 'items', { set: value => { state.items = value; } });
    state.root = state;
    vm.createContext(state);
    vm.runInContext(functions, state);
    return { state, requests, presented, flush: () => { while (deferred.length) deferred.shift()(); } };
}
{
    const h = harness();
    h.state.openItem(1);
    h.requests.shift().callback([item(8, 'Edit'), item(9, 'File')]);
    h.flush();
    const open = h.requests.shift();
    assert.equal(open.op, 'appmenu.open');
    assert.equal(open.payload.id, 8);
    assert.equal(h.requests.length, 0, 'wait for opened event before layout');
    open.callback({ ok: true });
    const layout = h.requests.shift();
    assert.equal(layout.id, 8);
    layout.callback([item(81, 'Copy', { hasChildren: false })]);
    assert.equal(h.presented[0][0], 8);
    assert.equal(h.presented[0][1].index, 0, 'use refreshed delegate, not the former index');
}
for (const fresh of [[], [item(2, 'Help')], [item(8, 'Edit', { enabled: false })]]) {
    const h = harness();
    h.state.openItem(1);
    h.requests.shift().callback(fresh);
    h.flush();
    assert.equal(h.requests.length, 0, 'never send old IDs after failed/missing/disabled refresh');
    assert.equal(h.presented.length, 0);
}
{
    const h = harness();
    h.state.openItem(1);
    h.state._openingSerial++;
    h.requests.shift().callback([item(8, 'Edit')]);
    h.flush();
    assert.equal(h.state.items, previous, 'stale response must not replace another application menu');
    assert.equal(h.requests.length, 0);
}
{
    const h = harness();
    let visible = true;
    h.state.menuPopup.hide = () => { throw new Error('animated hide can cancel the next opening'); };
    Object.defineProperty(h.state.menuPopup, 'visible', {
        get: () => visible,
        set: value => { visible = value; if (!value) h.state._openingSerial++; }
    });
    h.state.openItem(1);
    h.requests.shift().callback([item(8, 'Edit')]);
    h.flush();
    assert.equal(h.requests.shift().payload.id, 8, 'close must finish before issuing the new serial');
}
{
    // Owner-reported changes re-read the open menu without AboutToShow; only
    // the newest re-read is applied, and other menus are ignored.
    const h = harness();
    const replaced = [];
    Object.assign(h.state, { _changedSerial: -1, _reloadSerial: 0, popupRootId: 8 });
    h.state.menuPopup = { visible: true, replaceItems: items => replaced.push(items) };
    h.state.appMenuChanged({ service: 'other', path: '/menu' });
    assert.equal(h.requests.length, 0);
    h.state.appMenuChanged({ service: 'app', path: '/menu' });
    h.state.appMenuChanged({ service: 'app', path: '/menu' });
    const [older, newer] = h.requests.splice(0);
    assert.equal(newer.id, 8);
    assert.equal(newer.prepare, false);
    newer.callback([item(82, 'Paste', { hasChildren: false })]);
    older.callback([item(81, 'Copy', { hasChildren: false })]);
    assert.deepEqual(replaced.map(items => items[0].label), ['Paste'], 'a stale re-read never replaces a newer one');
    // A change before the popup is shown is remembered for that opening.
    h.state.menuPopup.visible = false;
    h.state._openingSerial = 5;
    h.state.appMenuChanged({ service: 'app', path: '/menu' });
    assert.equal(h.state._changedSerial, 5);
    assert.equal(h.requests.length, 0);
}
{
    // A change reported while the menu was being opened is replayed once it
    // is shown, and only for that opening.
    const present = qml.slice(qml.indexOf('    function presentMenu('), qml.indexOf('    function freshRoot('));
    for (const changedSerial of [3, 2]) {
        const deferred = [];
        let reloads = 0;
        const state = { _openingSerial: 3, _changedSerial: changedSerial, popupRootId: 0, popupAnchorItem: null,
            menuPopup: { visible: false, setItems() {}, show() { this.visible = true; }, anchor: { updateAnchor() {} } },
            Qt: { callLater: fn => deferred.push(fn) }, console: { info() {} }, reloadPopup: () => reloads++ };
        state.root = state;
        vm.createContext(state);
        vm.runInContext(present, state);
        state.presentMenu(8, { anchor: true }, [], 3);
        while (deferred.length) deferred.shift()();
        assert.equal(reloads, changedSerial === 3 ? 1 : 0);
    }
}
console.log('App menu refresh: identity, failure, ordering, stale callbacks and change re-reads passed');
