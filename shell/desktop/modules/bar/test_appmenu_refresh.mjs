import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import * as MenuKeys from '../common/ContextMenuKeys.mjs';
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

// How many titles the bar shows, with every title 50 px wide and 1 px apart.
const counting = qml => qml.slice(qml.indexOf('    function updateVisibleCount('), qml.indexOf('    // ContextMenu has a synchronous'));
function shownTitles(count, maximumWidth) {
    const state = { items: Array.from({ length: count }, (_, i) => item(i + 1, `Menu ${i}`)),
        maximumWidth, visibleCount: -1, itemWidth: () => 50 };
    vm.createContext(state);
    vm.runInContext(counting(readFileSync(new URL('./GlobalMenu.qml', import.meta.url), 'utf8')) + '\nupdateVisibleCount()', state);
    return state.visibleCount;
}
assert.equal(shownTitles(4, 203), 4, 'titles that fit exactly need no overflow button');
assert.equal(shownTitles(4, 230), 4, 'free space narrower than the button still shows every title');
assert.equal(shownTitles(4, 202), 3, 'an overflowing row keeps room for the button');
assert.equal(shownTitles(4, 185), 2);
assert.equal(shownTitles(4, 60), 0);
assert.equal(shownTitles(1, 50), 1, 'a single title that fits is not replaced by the button');
assert.equal(shownTitles(0, 0), 0);

// Execute the production opening functions with a controllable transport and
// deferred delegate recreation; no duplicate implementation of the flow.
const qml = readFileSync(new URL('./GlobalMenu.qml', import.meta.url), 'utf8');
const functions = qml.slice(qml.indexOf('    function freshRoot('), qml.indexOf('    onMaximumWidthChanged:'));
function harness() {
    const requests = [], deferred = [], presented = [];
    const state = { items: previous, _openingSerial: 0, visibleCount: 2,
        service: 'app', path: '/menu', popupRootId: 0, activeOpeningId: 0,
        _reloadSerial: 0, _changedSerial: -1, _browsing: false, _targetIndex: -1,
        MenuIdentity, menuPopup: { visible: false, hide() {}, replaceItems() {} },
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
    // Change re-reads skip AboutToShow, ignore other menus, and the newest wins.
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
    // A change during an opening is replayed once that opening is shown.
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
{
    // Menu mode starts with an opening and ends when it finds nothing to show.
    const h = harness();
    h.state.openItem(1);
    assert.equal(h.state._browsing, true);
    assert.equal(h.state._targetIndex, 1);
    h.requests.shift().callback([item(2, 'Help')]);
    h.flush();
    assert.equal(h.state._browsing, false, 'a failed opening ends menu mode');
    assert.equal(h.state._targetIndex, -1);
}
{
    // A newer opening keeps menu mode when an older one fails.
    const h = harness();
    h.state.openItem(0);
    const older = h.requests.shift();
    h.state.openItem(1);
    older.callback([]);
    h.flush();
    assert.equal(h.state._browsing, true);
    assert.equal(h.state._targetIndex, 1);
}
{
    // The menu shows before submenus it must fetch; a superseded load is dropped.
    const h = harness();
    const hydrations = [];
    const replaced = [];
    h.state.hydrate = (children, depth, done) => hydrations.push(done);
    h.state.menuPopup.replaceItems = items => replaced.push(items);
    h.state.openItem(1);
    h.requests.shift().callback([item(8, 'Edit')]);
    h.flush();
    h.requests.shift().callback({ ok: true });
    const children = [item(81, 'Paste Special')];
    h.requests.shift().callback(children);
    assert.equal(h.presented.length, 1, 'shown without waiting for nested submenus');
    assert.equal(h.presented[0][2], children);
    hydrations.shift()(['hydrated']);
    assert.deepEqual(replaced, [['hydrated']]);
    h.state.presentAndHydrate(8, {}, children, h.state._openingSerial);
    h.state._reloadSerial++;
    hydrations.shift()(['stale']);
    assert.equal(replaced.length, 1, 'a superseded load is dropped');
}
{
    // Submenus already loaded: the menu is built once, with them.
    const h = harness();
    const replaced = [];
    h.state.hydrate = (children, depth, done) => done(['hydrated']);
    h.state.menuPopup.replaceItems = items => replaced.push(items);
    h.state.presentAndHydrate(8, {}, [item(81, 'Cut', { hasChildren: false })], h.state._openingSerial);
    assert.deepEqual(h.presented.map(args => args[2]), [['hydrated']]);
    assert.equal(replaced.length, 0, 'rows are not built a second time');
}
{
    // ContextMenu pages: entering and leaving report the owner; re-reads keep it.
    const contextMenu = readFileSync(new URL('../common/ContextMenu.qml', import.meta.url), 'utf8');
    const pageFunctions = contextMenu.slice(contextMenu.indexOf('    function childrenFor('),
        contextMenu.indexOf('    function show()'));
    const entered = [], left = [];
    const menu = { MenuKeys, page: { items: [], parents: [], owners: [] }, rootItems: [],
        submenuEntered: owner => entered.push(owner.id), submenuLeft: owner => left.push(owner.id) };
    menu.root = menu;
    menu.pageMotion = { reset() {} };
    vm.createContext(menu);
    vm.runInContext(pageFunctions, menu);
    const tree = (pasteChildren = [item(31, 'Paste as Child', { hasChildren: false })]) => [
        item(10, 'Cut', { hasChildren: false }),
        item(20, 'Paste Special', { children: pasteChildren })];
    const first = tree();
    menu.rootItems = first;
    menu.page = { items: first, parents: [], owners: [] };
    menu.enter(menu.childrenFor(first[1]), first[1]);
    assert.deepEqual(entered, [20]);
    assert.equal(menu.page.items[0].label, 'Paste as Child');
    // Re-read with the same owner id: stay on the submenu, report nothing.
    const second = tree([item(32, 'Paste as Child (World)', { hasChildren: false })]);
    menu.replaceItems(second);
    assert.equal(menu.page.items[0].label, 'Paste as Child (World)');
    assert.equal(menu.page.owners[0], second[1]);
    assert.equal(menu.page.parents[0], second);
    assert.deepEqual(left, []);
    menu.back();
    assert.deepEqual(left, [20]);
    assert.equal(menu.page.items, second);
    // A submenu that is gone or empty falls back to the parent, reported closed.
    menu.enter(menu.childrenFor(second[1]), second[1]);
    menu.replaceItems([item(10, 'Cut', { hasChildren: false })]);
    assert.equal(menu.page.parents.length, 0);
    assert.deepEqual(left, [20, 20]);
    const third = tree();
    menu.replaceItems(third);
    menu.enter(menu.childrenFor(third[1]), third[1]);
    menu.replaceItems(tree([]));
    assert.equal(menu.page.parents.length, 0);
    assert.deepEqual(left, [20, 20, 20]);

    // Tray wrappers have no numeric id. Insert siblings at both levels and
    // keep the same live child and the new parent wrapper for Left.
    const owner = { text: 'More' }, child = { text: 'Run' };
    const original = [{ entry: owner, children: [{ entry: child }] }];
    menu.page = { items: original, parents: [], owners: [] };
    menu.enter(original[0].children, original[0]);
    menu.currentIndex = 0;
    const inserted = { entry: { text: 'New' } };
    const refreshed = [inserted, { entry: owner, children: [inserted, { entry: child }] }];
    menu.replaceItems(refreshed);
    assert.equal(menu.currentIndex, 1);
    assert.equal(menu.page.items[1].entry, child);
    assert.equal(menu.page.owners[0], refreshed[1]);
    menu.back();
    assert.equal(menu.page.items, refreshed);
}
{
    // An open menu's title click closes it, also after the press closed it.
    const h = harness();
    Object.assign(h.state, { _lastClosedTarget: -1, _lastClosedAt: 0 });
    h.state.menuPopup.visible = true;
    h.state._targetIndex = 1;
    assert.equal(h.state.pressClosesMenu(1), true);
    assert.equal(h.state.pressClosesMenu(0), false);
    h.state.menuPopup.visible = false;
    Object.assign(h.state, { _targetIndex: -1, _lastClosedTarget: 1, _lastClosedAt: Date.now() });
    assert.equal(h.state.pressClosesMenu(1), true, 'the press closed it just before');
    h.state._lastClosedAt = Date.now() - 1000;
    assert.equal(h.state.pressClosesMenu(1), false, 'a later click opens it again');
}
console.log('App menu refresh: identity, failure, ordering, stale callbacks, change re-reads, menu mode, early show, submenu pages and title toggle passed');
