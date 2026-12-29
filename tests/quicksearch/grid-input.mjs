import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { block, directory, keys, navigation } from './window-source.mjs';

const fixture = `import QtQuick
import QtTest
import "GridSelection.mjs" as GridSelection
import "SearchRanking.mjs" as Ranking

Item {
    id: root
    width: 500
    height: 220
    property int selectedIndex: 0
    property string selectedKey: ""
    property string mode: "file"
    property int resultCount: 20
    readonly property var results: Array.from({ length: resultCount },
        (_, index) => ({ kind: "file", path: "/item-" + index }))
    property int gridColumnCount: 5
    property string viewMode: "grid"
    property bool inputPanelIdle: true
    ${navigation}
    TextInput {
        id: searchInput
        width: parent.width
        text: "fixture"
        ${keys}
    }
    GridView {
        id: gridView
        y: 40
        width: 500
        height: 180
        cellWidth: 100
        cellHeight: 60
        clip: true
        model: root.resultCount
        currentIndex: root.selectedIndex
        property point lastPointer: Qt.point(-1, -1)
        ${block('function hoverResult(')}
        delegate: Item {
            id: gridResultItem
            required property int index
            width: 100
            height: 60
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                ${block('onPositionChanged: function (mouse)')}
            }
        }
    }
    TestCase {
        name: "QuickSearchGrid"
        when: windowShown
        function init() {
            root.resultCount = 20
            root.selectedIndex = 0
            gridView.forceLayout()
            gridView.positionViewAtBeginning()
            searchInput.forceActiveFocus()
            searchInput.cursorPosition = 3
        }
        function test_editing() {
            keyClick(Qt.Key_Right)
            compare(root.selectedIndex, 1)
            compare(searchInput.cursorPosition, 3)
            keyClick(Qt.Key_Left, Qt.ShiftModifier)
            compare(searchInput.selectedText, "x")
            compare(root.selectedIndex, 1)
            root.selectedIndex = 0
            for (const count of [1, 0]) {
                root.resultCount = count
                searchInput.deselect()
                searchInput.cursorPosition = 3
                keyClick(Qt.Key_Left)
                compare(searchInput.cursorPosition, 2)
                keyClick(Qt.Key_Right)
                compare(searchInput.cursorPosition, 3)
            }
        }
        function test_stationaryPointer() {
            mouseMove(gridView, 150, 30)
            tryCompare(root, "selectedIndex", 1)
            compare(root.selectedKey, "file:/item-1")
            for (let i = 0; i < 3; ++i)
                keyClick(Qt.Key_Down)
            tryCompare(gridView, "contentY", 60)
            waitForRendering(gridView, 250)
            compare(root.selectedIndex, 16)
            gridView.hoverResult(6, gridView.mapToItem(null, 150, 30))
            compare(root.selectedIndex, 16)
            compare(root.selectedKey, "file:/item-16")
            mouseMove(gridView, 155, 30)
            tryCompare(root, "selectedIndex", 6)
            compare(root.selectedKey, "file:/item-6")
        }
    }
}`;

const dir = mkdtempSync(join(tmpdir(), 'kos-grid-input-'));
try {
    copyFileSync(new URL('GridSelection.mjs', directory), join(dir, 'GridSelection.mjs'));
    copyFileSync(new URL('SearchRanking.mjs', directory), join(dir, 'SearchRanking.mjs'));
    writeFileSync(join(dir, 'tst_grid.qml'), fixture);
    const output = execFileSync(process.argv[2], ['-input', dir], {
        encoding: 'utf8', timeout: 15000,
        env: { ...process.env, QT_QPA_PLATFORM: 'offscreen', QT_QUICK_BACKEND: 'software' },
    });
    console.log(output.trim());
    assert.doesNotMatch(output, /ReferenceError|TypeError|Binding loop|Cannot assign/);
} finally {
    rmSync(dir, { recursive: true, force: true });
}
