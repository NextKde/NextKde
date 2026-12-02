// Geometry shared by DeskCenterWindow's edit-mode canvas and its tests.
// While the floating widget gallery is open it takes the left edge and the
// whole desktop is scaled into the strip that remains. Closing the gallery
// keeps the toolbar above the canvas and lets the canvas grow back into the
// freed left space. Both width and height are constrained so the scaled
// desktop never spills past the output or under the bar/dock.
export const galleryGap = 56;
export const canvasRightGap = 24;
// Space between the floating edit toolbar and the scaled canvas below it
// when the gallery is closed (the toolbar only overlaps the canvas' column
// while the gallery is open).
export const toolbarGap = 8;

export function editCanvasGeometry({
    width, height, topInset, bottomInset, leftInset, rightInset,
    galleryOpen = true, toolbarHeight = 0,
    toolbarBottom = topInset + Math.max(0, toolbarHeight),
    galleryX, galleryWidth,
    galleryGap: gap = galleryGap,
    canvasRightGap: edgeGap = canvasRightGap
}) {
    const freeLeft = galleryOpen
        ? galleryX + galleryWidth + gap
        : leftInset;
    // With the gallery open the toolbar shares the gallery's left column, so
    // the canvas may start at the top inset. Once the gallery closes the
    // canvas spans the full width and has to start below the toolbar's real
    // bottom edge (which sits below the top inset by the gallery margin).
    const freeTop = galleryOpen
        ? topInset
        : Math.max(topInset, toolbarBottom) + toolbarGap;
    const freeRight = width - rightInset - edgeGap;
    const freeBottom = height - bottomInset;
    const freeWidth = Math.max(1, freeRight - freeLeft);
    const freeHeight = Math.max(1, freeBottom - freeTop);
    const contentWidth = Math.max(1, width - leftInset - rightInset);
    const contentHeight = Math.max(1, height - topInset - bottomInset);
    // No readability floor: a fixed minimum made the scaled desktop overflow
    // the right edge on narrow outputs, where the gallery already leaves very
    // little room. Keep whatever scale actually fits in both dimensions.
    const scale = Math.min(
        1,
        freeWidth / contentWidth,
        freeHeight / contentHeight
    );
    const scaledWidth = contentWidth * scale;
    const scaledHeight = contentHeight * scale;
    return {
        freeLeft,
        freeTop,
        freeWidth,
        freeHeight,
        contentWidth,
        contentHeight,
        scale,
        scaledWidth,
        scaledHeight,
        // transformOrigin is the container's top-left, so a local point p
        // lands at x + p * scale. Centre the scaled content in the free
        // rectangle, then move its own (leftInset, topInset) origin to that
        // rectangle's edge.
        x: freeLeft + (freeWidth - scaledWidth) / 2 - scale * leftInset,
        y: freeTop + (freeHeight - scaledHeight) / 2 - scale * topInset,
        // The scaled canvas' bounds in window coordinates, for hit-testing
        // clicks inside versus outside the editing desktop.
        canvasLeft: freeLeft + (freeWidth - scaledWidth) / 2,
        canvasTop: freeTop + (freeHeight - scaledHeight) / 2,
        canvasWidth: scaledWidth,
        canvasHeight: scaledHeight
    };
}
