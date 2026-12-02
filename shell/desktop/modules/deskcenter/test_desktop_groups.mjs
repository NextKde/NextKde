import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { CATEGORY_ORDER, buildGroups, categoryOf, iconName, labelKey }
    from './DesktopGroups.mjs';
import { editCanvasGeometry } from './DesktopEditCanvas.mjs';

function assertClose(actual, expected, message) {
    assert.ok(Math.abs(actual - expected) < 1e-9,
        `${message}: ${actual} != ${expected}`);
}

// Return the complete brace-delimited QML block containing the marker. QML
// comments and string literals can contain braces, so a simple indexOf() for
// the next closing brace is not enough.
function qmlBlock(source, marker) {
    const markerIndex = source.indexOf(marker);
    assert.ok(markerIndex >= 0, `${marker} not found`);
    const start = source.lastIndexOf('{', markerIndex);
    assert.ok(start >= 0, `${marker} has no opening brace`);
    let depth = 0;
    let quote = null;
    let escaped = false;
    let lineComment = false;
    let blockComment = false;
    for (let index = start; index < source.length; ++index) {
        const character = source[index];
        const next = source[index + 1];
        if (lineComment) {
            if (character === '\n') lineComment = false;
            continue;
        }
        if (blockComment) {
            if (character === '*' && next === '/') {
                blockComment = false;
                ++index;
            }
            continue;
        }
        if (quote !== null) {
            if (escaped) escaped = false;
            else if (character === '\\') escaped = true;
            else if (character === quote) quote = null;
            continue;
        }
        if (character === '/' && next === '/') {
            lineComment = true;
            ++index;
        } else if (character === '/' && next === '*') {
            blockComment = true;
            ++index;
        } else if (character === '"' || character === "'") {
            quote = character;
        } else if (character === '{') {
            ++depth;
        } else if (character === '}' && --depth === 0) {
            return source.slice(start, index + 1);
        }
    }
    return null;
}

// ── Edit-mode canvas geometry ──
// The floating gallery owns the left edge; the whole desktop is scaled into
// the strip that remains and must stay clear of the output's right edge.
const normalCanvas = editCanvasGeometry({
    width: 1920, height: 1080,
    topInset: 32, bottomInset: 72, leftInset: 0, rightInset: 0,
    galleryX: 12, galleryWidth: 320
});
assert.equal(normalCanvas.freeLeft, 388);
assert.equal(normalCanvas.freeWidth, 1508);
assert.equal(normalCanvas.contentWidth, 1920);
assert.equal(normalCanvas.contentHeight, 976);
assertClose(normalCanvas.scale, 1508 / 1920, 'normal edit scale');
assertClose(normalCanvas.x, 388, 'normal edit x');
assertClose(normalCanvas.y + 32 * normalCanvas.scale,
    32 + (976 - 976 * normalCanvas.scale) / 2,
    'the desktop stays vertically centred');
assert.ok(normalCanvas.x + normalCanvas.contentWidth * normalCanvas.scale <= 1920,
    'the scaled desktop stays inside the output');
assertClose(normalCanvas.canvasLeft, 388, 'canvas hit area starts at the free strip');
assertClose(normalCanvas.canvasWidth, normalCanvas.contentWidth * normalCanvas.scale,
    'canvas hit area matches the scaled content');

// Closing the gallery frees the left column, but the toolbar stays above the
// canvas; the desktop grows into that space and centres in both dimensions.
const closedCanvas = editCanvasGeometry({
    width: 1920, height: 1080,
    topInset: 32, bottomInset: 72, leftInset: 0, rightInset: 0,
    galleryOpen: false, toolbarHeight: 44, toolbarBottom: 32 + 12 + 44,
    galleryX: 12, galleryWidth: 320
});
assert.equal(closedCanvas.freeLeft, 0);
assert.equal(closedCanvas.freeTop, 32 + 12 + 44 + 8,
    'the canvas starts below the floating toolbar, including its top margin');
assert.equal(closedCanvas.freeWidth, 1920 - 24);
assert.ok(closedCanvas.scale > normalCanvas.scale,
    'closing the gallery enlarges the canvas');
assertClose(closedCanvas.scale, Math.min(1, (1920 - 24) / 1920,
    (1080 - 72 - 96) / 976), 'closed edit scale fits both dimensions');
assertClose(closedCanvas.canvasLeft,
    (1920 - 24 - 1920 * closedCanvas.scale) / 2,
    'the closed canvas is horizontally centred in the free area');
assertClose(closedCanvas.canvasTop,
    closedCanvas.freeTop + (closedCanvas.freeHeight
        - 976 * closedCanvas.scale) / 2,
    'the closed canvas is vertically centred below the toolbar');
assert.ok(closedCanvas.canvasTop >= closedCanvas.freeTop,
    'the toolbar never covers the closed canvas');

// A short output is height-limited rather than width-limited.
const shortCanvas = editCanvasGeometry({
    width: 1920, height: 700,
    topInset: 32, bottomInset: 72, leftInset: 0, rightInset: 0,
    galleryOpen: false, toolbarHeight: 44, toolbarBottom: 32 + 12 + 44,
    galleryX: 12, galleryWidth: 320
});
assertClose(shortCanvas.scale,
    (700 - 72 - 96) / (700 - 32 - 72),
    'height constrains the scale when the free strip is short');
assert.ok(shortCanvas.canvasHeight <= shortCanvas.freeHeight + 1e-9,
    'the scaled canvas stays inside the free height');

// A 640px-wide output used to hit the 0.4 readability floor and spill under
// the gallery. The free strip wins now: no floor, and the right gap survives.
const narrowCanvas = editCanvasGeometry({
    width: 640, height: 480,
    topInset: 0, bottomInset: 0, leftInset: 0, rightInset: 0,
    galleryX: 12, galleryWidth: 360
});
assert.equal(narrowCanvas.freeLeft, 428);
assert.equal(narrowCanvas.freeWidth, 188);
assert.ok(narrowCanvas.scale < 0.4,
    'narrow outputs must scale below the old readability floor');
assertClose(narrowCanvas.scale, 188 / 640, 'narrow edit scale');
assertClose(narrowCanvas.x + 640 * narrowCanvas.scale,
    narrowCanvas.freeLeft + narrowCanvas.freeWidth,
    'the scaled right edge lands inside the free strip');
assertClose(narrowCanvas.x + narrowCanvas.contentWidth * narrowCanvas.scale,
    616, 'the right-edge gap is preserved');
assert.ok(narrowCanvas.x + narrowCanvas.contentWidth * narrowCanvas.scale <= 640);

// The four preset categories and their fixed display order.
assert.deepEqual(CATEGORY_ORDER, ['shortcuts', 'pictures', 'folders', 'files']);

// Known kinds map to their own category; every other kind is a file.
assert.equal(categoryOf('launcher'), 'shortcuts');
assert.equal(categoryOf('image'), 'pictures');
assert.equal(categoryOf('folder'), 'folders');
for (const kind of ['file', 'pdf', 'text', 'code', 'video', 'archive', '', undefined])
    assert.equal(categoryOf(kind), 'files', `fallback for ${String(kind)}`);

// Display labels stay stable source strings for I18n.
assert.equal(labelKey('shortcuts'), 'App shortcuts');
assert.equal(labelKey('pictures'), 'Pictures');
assert.equal(labelKey('folders'), 'Folders');
assert.equal(labelKey('files'), 'Files');
assert.equal(labelKey('unknown'), '');

// Each tab has a bundled glyph that exists in the shell's icon map.
assert.equal(iconName('shortcuts'), 'desktop.file.launcher');
assert.equal(iconName('pictures'), 'desktop.file.image');
assert.equal(iconName('folders'), 'desktop.file.folder');
assert.equal(iconName('files'), 'desktop.file.text');
assert.equal(iconName('unknown'), 'desktop.file.text');

// Empty categories disappear, and the remaining groups keep the preset order.
const entries = [
    { path: '/d/report.pdf', kind: 'pdf' },
    { path: '/d/photo.png', kind: 'image' },
    { path: '/d/App.desktop', kind: 'launcher' },
    { path: '/d/Projects', kind: 'folder' },
    { path: '/d/notes.txt', kind: 'text' },
    { path: '/d/photo2.jpg', kind: 'image' }
];
const groups = buildGroups(entries);
assert.deepEqual(groups.map(group => group.category),
    ['shortcuts', 'pictures', 'folders', 'files']);
assert.deepEqual(groups[0].entries.map(entry => entry.path), ['/d/App.desktop']);
assert.deepEqual(groups[1].entries.map(entry => entry.path),
    ['/d/photo.png', '/d/photo2.jpg']);
assert.deepEqual(groups[2].entries.map(entry => entry.path), ['/d/Projects']);
assert.deepEqual(groups[3].entries.map(entry => entry.path),
    ['/d/report.pdf', '/d/notes.txt']);

// Only non-empty categories are returned.
assert.deepEqual(buildGroups([{ path: '/d/photo.png', kind: 'image' }])
    .map(group => group.category), ['pictures']);
assert.deepEqual(buildGroups([]), []);
assert.deepEqual(buildGroups(null), []);

// Building groups never mutates the caller's entries.
const untouched = entries.slice();
buildGroups(entries);
assert.deepEqual(entries, untouched);
assert.notEqual(buildGroups(entries)[3].entries, entries[3]);

// ── QML wiring ──
// The pure mapping only matters if the widget definition, visibility, menu,
// content loader and the normal grid's visibility stay connected.
const qml = name => readFileSync(new URL('./' + name, import.meta.url), 'utf8');
const deskcenter = qml('DeskCenterWindow.qml');
const service = qml('DesktopFilesService.qml');
const view = qml('DesktopGroupsContent.qml');
const deskwidget = qml('DeskWidgetCard.qml');
const memberIcon = qml('DesktopGroupMemberIcon.qml');
const config = qml('DeskCenterConfigService.qml');
const gallery = qml('WidgetGallery.qml');
const galleryService = qml('WidgetGalleryService.qml');
const galleryWindow = qml('WidgetGalleryWindow.qml');
const layout = qml('WidgetLayout.mjs');
const qmldir = qml('qmldir');
const freeSlotDesktop = qml('FreeSlotDesktopDemo.qml');

assert.match(service, /property string groupSelectedCategory: "shortcuts"/);
assert.match(service, /function setGroupSelectedCategory\(category\)/);
assert.ok(!service.includes('groupByType'), 'widget visibility owns the mode');
assert.ok(!service.includes('groupPanelJson'), 'widget layout owns the geometry');
assert.match(service, /function pasteImageToDesktop\(output\)/);
assert.match(service, /"clipboard\.save-image"/);
assert.match(service, /I18n\.tr\("Clipboard image"\)/);
assert.match(service, /No files or images to paste in the clipboard/);
assert.match(deskcenter,
    /_ctxCheck\(I18n\.tr\("Grouped View"\), "toggleGroupsWidget"/);
assert.match(deskcenter, /case "toggleGroupsWidget": \{/);
assert.match(deskcenter,
    /AppearanceConfigService\.setDeskCenterWidgetVisible\("groups"/);
assert.match(deskcenter, /readonly property bool groupsWidgetVisible/);
assert.match(deskcenter, /readonly property bool groupsWidgetShown/);
assert.match(deskcenter,
    /visible: !root\.groupsWidgetShown/,
    'the normal icon surface must hide while the groups widget is shown');
assert.match(deskcenter, /enabled: root\.groupsWidgetShown/);
assert.match(deskcenter, /groupsWidgetDefinition/);
assert.match(deskcenter, /flowWidgetDefinitions/);
assert.match(deskcenter, /flowWidgetLayout/);
assert.match(deskcenter, /groupsPlacement/);
assert.match(deskcenter, /WidgetLayout\.placeAnchoredWidget/);
assert.match(deskcenter, /WidgetLayout\.insetRightEdge\(/,
    'the anchored card keeps the visible right margin');
assert.match(deskcenter, /WidgetLayout\.maxSpanFor/);
assert.match(deskcenter, /maxDropColumns/);
assert.match(deskcenter, /allowColorArtwork: modelData\.id !== "groups"/);
assert.match(deskcenter, /card\.modelData\.id === "groups"/);
assert.match(deskcenter, /DesktopGroupsContent \{/);
// Editing chrome lives in the floating WidgetGalleryWindow (driven by
// WidgetGalleryService). The edit session and the gallery are separate
// states: entering edit mode starts the session and opens the gallery, while
// the gallery's × only hides the panel.
assert.match(deskcenter, /WidgetGalleryService\.beginEdit\(root\.screen\)/,
    'entering edit mode begins the session through the service');
assert.match(deskcenter, /WidgetGalleryService\.endEdit\(\)/,
    'leaving edit mode ends the whole session');
assert.match(deskcenter, /function onEditExitRequested\(\)/,
    'the toolbar exit reaches the desktop through the service');
assert.match(deskcenter, /restoreKeyboardFocus/,
    'external activation exits without stealing focus back');
assert.match(deskcenter, /WindowService\.activeWindowId/,
    'application activation is detected through WindowService');
assert.match(deskcenter, /WindowService\.kwinActiveDesktop/,
    'desktop focus must not count as an application activation');
assert.match(deskcenter, /editActivationTimer\.restart\(\)/,
    'activation checks are debounced across transient focus loss');
assert.match(deskcenter,
    /galleryOpen: WidgetGalleryService\.open/,
    'closing the gallery lets the canvas use the freed left space');
assert.match(deskcenter,
    /toolbarHeight: WidgetGalleryService\.toolbarHeight/,
    'the canvas clears the floating toolbar height');
assert.match(deskcenter, /readonly property real galleryX:/);
assert.match(deskcenter, /readonly property real galleryY:/);
// Edit mode gives the desktop away instead of covering it with the panel:
// the gallery floats between the top bar and the Dock, with a margin on
// every side, and the whole desktop container zooms clear of it. The
// catalog search lives in that sidebar rather than in a separate edit
// toolbar. The wallpaper is a separate surface, so the animated transform is
// mirrored through DesktopEditCanvasService.
assert.match(deskcenter, /objectName: "desktop-content"/,
    'edit mode needs one container for the whole desktop');
assert.match(deskcenter, /import "DesktopEditCanvas\.mjs" as DesktopEditCanvas/);
assert.match(deskcenter, /DesktopEditCanvas\.editCanvasGeometry\(\{/,
    'the edit transform comes from the shared geometry helper');
assert.match(deskcenter, /readonly property real editScale: editCanvas\.scale/);
assert.match(deskcenter, /scale: root\.editMode \? editScale : 1/,
    'leaving edit mode restores the identity scale');
assert.match(deskcenter, /x: root\.editMode \? restingX : 0/);
assert.match(deskcenter, /y: root\.editMode \? restingY : 0/);
assert.ok(!deskcenter.includes('Math.max(0.4'),
    'narrow outputs must be allowed below the old readability floor');
// The zoom wrapper must contain both desktop surfaces, or one of them would
// stay behind at full size while the other shrinks.
const contentBlock = qmlBlock(deskcenter, 'id: desktopContent');
assert.ok(contentBlock, 'desktop content wrapper not found');
assert.match(contentBlock, /id: desktopFileGrid/);
assert.match(contentBlock, /id: freeSlotDesktop/);
assert.match(deskcenter, /sceneScale: desktopContent\.scale/,
    'free-slot drags convert scene translations back to canvas pixels');

// DragHandler.activeTranslation is reported in scene coordinates. Inside the
// zoomed desktop it must be converted to canvas-local pixels before it becomes
// a card or reorder offset, or the pointer and the dragged content drift apart.
const cardOffsetStart = deskcenter.indexOf('card.dragOffsetX = activeTranslation.x');
assert.ok(cardOffsetStart >= 0, 'widget drag handler not found');
const cardHandlerStart =
    deskcenter.lastIndexOf('onActiveTranslationChanged', cardOffsetStart);
assert.ok(cardHandlerStart >= 0);
const cardDragBlock = deskcenter.slice(cardHandlerStart, cardOffsetStart + 200);
assert.match(cardDragBlock,
    /const scale = desktopContent\.scale > 0 \? desktopContent\.scale : 1/);
assert.match(cardDragBlock,
    /card\.dragOffsetX = activeTranslation\.x \/ scale/);
assert.match(cardDragBlock,
    /card\.dragOffsetY = activeTranslation\.y \/ scale/);

const reorderOffsetStart =
    deskcenter.indexOf('const offsetX = handler.activeTranslation.x');
assert.ok(reorderOffsetStart >= 0, 'file reorder drag handler not found');
const reorderHandlerStart =
    deskcenter.lastIndexOf('onActiveTranslationChanged', reorderOffsetStart);
assert.ok(reorderHandlerStart >= 0);
const reorderDragBlock = deskcenter.slice(reorderHandlerStart,
    reorderOffsetStart + 300);
assert.match(reorderDragBlock,
    /const scale = desktopContent\.scale > 0 \? desktopContent\.scale : 1/);
assert.match(reorderDragBlock,
    /const offsetX = handler\.activeTranslation\.x \/ scale/);
assert.match(reorderDragBlock,
    /const offsetY = handler\.activeTranslation\.y \/ scale/);
assert.match(reorderDragBlock,
    /reorderPointerX = desktopFileGrid\.reorderPressPointerX \+ offsetX/,
    'the converted offset is not scaled a second time');

const groupOffsetStart =
    freeSlotDesktop.indexOf('root.groupDragOffset = Qt.point(');
assert.ok(groupOffsetStart >= 0, 'free-slot group drag handler not found');
const groupHandlerStart =
    freeSlotDesktop.lastIndexOf('onActiveTranslationChanged', groupOffsetStart);
assert.ok(groupHandlerStart >= 0);
const groupDragBlock = freeSlotDesktop.slice(groupHandlerStart,
    groupOffsetStart + 250);
assert.match(groupDragBlock,
    /const scale = root\.sceneScale > 0 \? root\.sceneScale : 1/);
assert.match(groupDragBlock, /activeTranslation\.x \/ scale/);
assert.match(groupDragBlock, /activeTranslation\.y \/ scale/);
assert.match(groupDragBlock, /root\.dragCenter = root\.mapFromItem\(dragVisual/,
    'mapFromItem already returns canvas-local coordinates');

assert.match(gallery, /objectName: "widget-gallery-search"/,
    'the catalog search lives in the gallery sidebar');
assert.match(gallery, /onTextChanged: root\.query = text/,
    'typing in the sidebar search filters the catalog');
assert.match(gallery,
    /function begin\(\) \{\s*if \(!visible\) return\s*[\s\S]*?search\.forceActiveFocus\(\)/,
    'opening the gallery focuses its search box');
assert.match(gallery,
    /anchors \{ top: search\.bottom; topMargin: 8; bottom: parent\.bottom \}/,
    'the category list starts below the search box');
assert.ok(!galleryService.includes('searchQuery'),
    'the gallery owns its search text; no cross-window query is needed');
assert.ok(!galleryWindow.includes('query: WidgetGalleryService'),
    'the gallery window no longer forwards a toolbar query');
// The header's × closes only the gallery; Escape dismisses one layer per
// press (category popup, populated search, gallery). The host window's
// toolbar takes over the next Escape layer and owns Exit Edit Mode.
assert.match(gallery, /signal closeRequested\(\)/);
assert.match(gallery,
    /objectName: "widget-gallery-close-button"/,
    'the gallery header offers an explicit close control');
assert.match(gallery, /name: "action\.close"/,
    'the close control uses an × glyph, not a checkmark');
assert.match(gallery, /Accessible\.name: I18n\.tr\("Close Widget Gallery"\)/);
assert.match(gallery, /onClicked: root\.closeRequested\(\)/);
assert.ok(!gallery.includes('widget-gallery-done-button'),
    'the old Done button is replaced by the close control');
assert.match(gallery,
    /Keys\.onEscapePressed: function\(event\) \{\s*WidgetGalleryService\.handleEscape\(\)/,
    'both windows route Escape through the shared layer order');
assert.match(gallery,
    /function onGalleryMenuCollapseRequested\(\) \{ compactCategories\.popup\.close\(\) \}/,
    'Escape first dismisses the category popup');
assert.match(gallery,
    /function onGallerySearchClearRequested\(\)/,
    'Escape clears a populated search before closing');
assert.match(galleryService, /function handleEscape\(\)/);
assert.match(galleryService, /service\.galleryMenuCollapseRequested\(\)/);
assert.match(galleryService, /service\.gallerySearchClearRequested\(\)/);
assert.match(galleryService,
    /service\.open && String\(service\.gallerySearchText \|\| ""\)\.length > 0/);
assert.match(deskcenter, /WidgetGalleryService\.handleEscape\(\)/,
    'the desktop keyboard uses the same Escape precedence');
assert.match(gallery, /model: root\.groupedEntries/,
    'the preview model survives hide/reopen so scroll and delegates persist');
assert.ok(!gallery.includes('model: root.visible ? root.groupedEntries : []'),
    'hiding the gallery must not clear the preview model');
assert.match(galleryWindow, /objectName: "widget-edit-toolbar"/);
assert.match(galleryWindow, /objectName: "widget-edit-add-button"/);
assert.match(galleryWindow, /objectName: "widget-edit-exit-button"/);
assert.match(galleryWindow, /I18n\.tr\("Add Widgets"\)/);
assert.match(galleryWindow, /I18n\.tr\("Exit Edit Mode"\)/);
assert.match(galleryWindow, /WidgetGalleryService\.requestEditExit\(\)/);
assert.match(galleryWindow,
    /if \(!WidgetGalleryService\.editSessionActive\)\s*WidgetGalleryService\.hide\(\)/,
    'the standalone Dock gallery closes before Settings takes the foreground');
assert.match(galleryWindow, /WidgetGalleryService\.hide\(\)/,
    'the gallery × only hides the panel');
assert.match(galleryWindow, /WidgetGalleryService\.editSessionActive/,
    'the gallery window stays mapped while editing with the gallery closed');
assert.match(galleryWindow, /property: "toolbarHeight"/,
    'the window publishes its actual toolbar height');
assert.match(galleryWindow, /property: "gallerySearchText"/,
    'the window publishes the search state for shared Escape handling');
assert.match(galleryWindow, /property: "galleryMenuOpen"/,
    'the window publishes the category popup state');
assert.match(galleryService, /property bool editSessionActive: false/);
assert.match(galleryService, /signal editExitRequested\(\)/);
assert.match(galleryService, /function beginEdit\(screen = null\)/);
assert.match(galleryService, /function endEdit\(\)/);
assert.match(galleryService,
    /function hide\(\) \{\s*service\.minimized = false\s*service\.open = false\s*\}/,
    'hide() closes the gallery without ending the edit session');
assert.match(deskcenter, /target: DesktopEditCanvasService/);
assert.match(deskcenter, /property: "scale"; value: desktopContent\.scale/,
    'the wallpaper follows the animated desktop transform');
// The old dim/frame treatment is gone: the scaled wallpaper canvas marks the
// desktop edge now.
assert.ok(!deskcenter.includes('import QtQuick.Shapes'));
assert.ok(!deskcenter.includes('edit-canvas-scrim'));
assert.ok(!deskcenter.includes('edit-canvas-frame'));
// The gallery is KDE's floating widget explorer: it keeps a margin from the
// screen's left edge, starts below the top bar and ends above the Dock, and
// its frame is rounded on all four corners.
assert.match(deskcenter, /readonly property real galleryMargin: 12/);
assert.match(deskcenter,
    /readonly property real galleryX:\s*\(root\.leftDockReserved \? root\.leftInset : 0\) \+ root\.galleryMargin/);
assert.match(deskcenter,
    /readonly property real galleryY: root\.topInset \+ root\.galleryMargin/);
assert.match(deskcenter,
    /readonly property real galleryHeight: Math\.max\(180,\s*root\.height - root\.galleryY - root\.galleryBottomInset - root\.galleryMargin\)/);
const galleryQml = qml('WidgetGallery.qml');
assert.match(galleryQml,
    /readonly property real cornerRadius: Math\.min\(\s*AppearanceTokens\.surface\.pick/,
    'the floating explorer is rounded on all four corners');
const commonQmldir = readFileSync(
    new URL('../common/qmldir', import.meta.url), 'utf8');
assert.match(commonQmldir,
    /singleton DesktopEditCanvasService 1\.0 DesktopEditCanvasService\.qml/);
// The wallpaper lives in its own surface, so it must consume that transform
// or the zoomed desktop would float over an unscaled full-screen wallpaper.
const spatialWallpaper = readFileSync(
    new URL('../wallpaper/SpatialWallpaperWindow.qml', import.meta.url), 'utf8');
assert.match(spatialWallpaper, /id: wallpaperCanvas/);
assert.match(spatialWallpaper, /scale: root\.editCanvasScale/);
assert.match(spatialWallpaper, /DesktopEditCanvasService\.screenName/);
assert.match(spatialWallpaper, /id: editCanvasBackdrop/);

// The edit transform and the dim backdrop settle on the shared curve rather
// than leaving one side of the two-surface animation on OutCubic.
const canvasAnimationStart =
    deskcenter.indexOf('readonly property var editCanvas');
const canvasAnimationEnd =
    deskcenter.indexOf('id: widgetDropPreview', canvasAnimationStart);
assert.ok(canvasAnimationStart >= 0 && canvasAnimationEnd > canvasAnimationStart);
const canvasAnimation =
    deskcenter.slice(canvasAnimationStart, canvasAnimationEnd);
assert.match(canvasAnimation, /Behavior on scale \{[\s\S]*?settleCurve/);
assert.match(canvasAnimation, /Behavior on x \{[\s\S]*?settleCurve/);
assert.match(canvasAnimation, /Behavior on y \{[\s\S]*?settleCurve/);
assert.ok(!canvasAnimation.includes('Easing.OutCubic'),
    'the edit canvas no longer uses OutCubic');
const backdropStart = spatialWallpaper.indexOf('id: editCanvasBackdrop');
const backdropEnd = spatialWallpaper.indexOf('id: wallpaperCanvas');
assert.ok(backdropStart >= 0 && backdropEnd > backdropStart);
const backdropBlock = spatialWallpaper.slice(backdropStart, backdropEnd);
assert.match(backdropBlock, /settleCurve/);
assert.ok(!backdropBlock.includes('Easing.OutCubic'),
    'the edit backdrop follows the same settle curve');

assert.ok(!deskcenter.includes('DesktopGroupsView'),
    'the standalone view is replaced by the widget content');
assert.ok(!deskcenter.includes('desktopGroupsView.blurRegion'),
    'the widget blur union already includes the card');
assert.ok(!qmldir.includes('DesktopGroupsView'));
assert.match(qmldir, /DesktopGroupsContent 1\.0 DesktopGroupsContent\.qml/);

assert.match(config, /groups: "medium"/);
assert.match(config, /"groups"/);
assert.match(layout, /groups: \{ small: \[2, 2\], medium: \[2, 3\], large: \[3, 3\] \}/);
assert.match(layout, /export function placeAnchoredWidget/);
assert.match(layout, /export function maxSpanFor/);
assert.match(layout, /export function minSpanFor/);
assert.match(layout, /\["2x2", "2x3", "3x2", "3x3"\]/,
    'the grouped view offers only its four readable spans');
assert.match(deskcenter, /WidgetLayout\.minSpanFor/);
assert.match(deskcenter, /readonly property var sizeLimit:[\s\S]*?WidgetLayout\.maxSpanFor/);
assert.match(deskcenter, /readonly property var sizeFloor:[\s\S]*?WidgetLayout\.minSpanFor/);
assert.match(deskcenter, /maximumColumns: card\.sizeLimit\[0\]/);
assert.match(deskcenter, /maximumRows: card\.sizeLimit\[1\]/);
assert.match(deskcenter, /minimumColumns: card\.sizeFloor\[0\]/);
assert.match(deskcenter, /minimumRows: card\.sizeFloor\[1\]/);

assert.match(view, /DesktopGroups\.buildGroups\(entries\)/);
assert.match(view, /^Item \{/m);
assert.match(view, /property bool editing: false/);
assert.match(view, /DesktopGroups\.CATEGORY_ORDER/);
assert.match(view, /function selectCategory\(category\)/);
assert.match(view, /signal categorySelected\(string category\)/);
assert.match(view, /ListModel \{ id: contentModel \}/);
assert.ok(!view.includes('PanelGeometry'), 'widget layout owns the geometry');
assert.ok(!view.includes('geometryCommitted'), 'widget layout owns resize');
assert.ok(!view.includes('availableWidth'), 'the widget delegate owns size');
assert.ok(!view.includes('DragHandler'), 'widget edit mode owns moving');
assert.match(view, /name: "search\.query"/);
assert.match(view, /function openSearch\(\)/);
assert.match(view, /function closeSearch\(\)/);
assert.match(view, /function entryMatches\(entry\)/);
assert.match(view, /root\.entryMatches\(entry\)/);
assert.match(view, /I18n\.tr\("Search this type"\)/);
assert.match(view, /I18n\.tr\("No results"\)/);
assert.match(view, /TextInput \{/);

// ── P0 file operations and display parity ──
// Members reuse the desktop's shared file menu through a signal; the card
// owns an inline editor because the normal icon field is hidden.
assert.match(view, /property bool showExtensions: true/);
assert.match(view, /property var folderCustomizations/);
assert.match(view, /signal contextMenuRequested\(var entry, real x, real y\)/);
assert.match(view, /function displayName\(entry\)/);
assert.match(view, /function beginRename\(path\)/);
assert.match(view, /function commitRename\(entry, name\)/);
assert.match(view, /property var renameCallback: null/);
assert.match(view, /onDoubleTapped/);
assert.match(view, /contextMenuRequested\(tile\.entry/);
assert.match(view, /onActiveFocusChanged/);
assert.match(view, /Keys\.onReturnPressed/);
assert.match(view, /folderCustom: tile\.custom/);
assert.match(view, /tile\.custom\.color/);
// Member artwork and the grid metrics follow the desktop icon size setting.
assert.match(view, /property int iconSize: 56/);
assert.match(view, /readonly property int cellHeight/);
assert.match(view, /readonly property int columnWidth/);
assert.match(view, /readonly property int labelFontSize/);
assert.match(view, /Math\.floor\(width \/ root\.columnWidth\)/);
assert.match(view, /cellHeight: root\.cellHeight/);
assert.match(view, /size: root\.iconSize/);
assert.match(view, /pixelSize: root\.labelFontSize/);
// Single selection gives the same visible feedback as the normal icon field.
assert.match(view, /property string selectedPath: ""/);
assert.match(view, /function isSelected\(path\)/);
assert.match(view, /function selectOnly\(path\)/);
assert.match(view, /root\.selectOnly\(tile\.path\)/);
assert.match(view, /root\.isSelected\(tile\.path\)/);
assert.match(view, /id: tileHover/);
assert.match(view, /tileHover\.hovered/);
assert.match(deskcenter,
    /iconSize: desktopFileGrid\.desktopLayout\.iconSize/);
assert.match(deskcenter, /property var groupsContentItem/);
assert.match(deskcenter, /function beginGroupsRename\(entry\)/);
assert.match(deskcenter, /root\.beginGroupsRename\(entry\)/);
assert.match(deskcenter, /onContextMenuRequested: function\(entry, x, y\)/);
assert.match(deskcenter, /desktopFileGrid\.showMenu\(entry,/);
assert.match(deskcenter,
    /showExtensions: desktopFileGrid\.desktopLayout\.showExtensions/);
assert.match(deskcenter,
    /folderCustomizations: desktopFileGrid\._folderCustomCache/);
assert.match(deskcenter, /renameCallback: function\(entry, name\)/);
assert.match(memberIcon, /property var folderCustom: null/);
assert.match(memberIcon, /folderCustomized/);
assert.match(memberIcon, /DesktopFolderIcon \{/);
assert.ok(view.includes('id: searchField'), 'search field must exist');
assert.ok(!view.includes('LiquidTextField'),
    'the search bubble uses the widget palette, not a second liquid control');
assert.ok(!view.includes('searchType'),
    'type switching belongs to the left tabs, not the search bubble');
const closeStart = view.indexOf('function closeSearch()');
const closeEnd = view.indexOf('function toggleSearch()');
assert.ok(closeStart >= 0 && closeEnd > closeStart,
    'closeSearch moved; update this test');
const closeBody = view.slice(closeStart, closeEnd);
assert.ok(!closeBody.includes('searchField.text = ""'),
    'closing the bubble must not clear the visible query');
assert.ok(!closeBody.includes('searchQuery = ""'),
    'closing the bubble must not clear the active filter');
assert.match(view, /onEditingChanged/);
assert.match(deskwidget, /property bool allowColorArtwork: true/);

// ── Category picker ──
// The gallery docks to the left of the desktop, so the compact ComboBox is the
// normal category picker: it carries the same glass language as the sidebar
// list, keeps an activatable ItemDelegate (ComboBox wires each delegate's
// clicked() to activate the item), and its popup stays inside the panel so the
// overlay's input mask never lets a click fall through.
assert.match(gallery, /objectName: "widget-gallery-category-select"/);
assert.match(gallery, /delegate: Controls\.ItemDelegate \{/,
    'ComboBox activation needs an AbstractButton delegate');
assert.match(gallery, /onActivated: root\.selectedCategory = currentValue/);
assert.match(gallery, /function syncIndex\(\)/,
    'setModel() resets currentIndex, so the picker re-derives it');
assert.match(gallery, /model: compactCategories\.delegateModel/);
assert.match(gallery, /currentIndex: compactCategories\.highlightedIndex/);
assert.match(gallery,
    /Math\.min\(contentItem\.implicitHeight \+ topPadding \+ bottomPadding, available\)/,
    'the option popup is clamped to the panel height');
assert.match(gallery, /name: "chevron_down"/);
// KDE's explorer keeps the search and the category filter on one row: the
// picker anchors to the right edge and the search takes the width left over.
assert.match(gallery, /anchors \{ top: parent\.top; right: parent\.right \}/,
    'the category picker sits at the end of the search row');
assert.match(gallery,
    /Math\.max\(1, parent\.width - compactCategories\.width - 8\)/,
    'the search shares its row with the category picker');
assert.match(gallery, /name: "funnel"/,
    'the category picker reads as a filter menu');
assert.match(gallery, /name: "search\.query"/,
    'the search box carries a magnifier glyph');
assert.match(gallery,
    /height: root\.compact \? 32 : parent\.height - footer\.height - 28/,
    'the compact search/filter row is one control tall');

console.log('DESKTOP_GROUPS_PASS');
