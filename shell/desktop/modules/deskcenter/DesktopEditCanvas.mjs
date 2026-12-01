// Geometry shared by DeskCenterWindow's edit-mode canvas and its tests.
// The floating widget gallery takes the left edge; the whole desktop is
// scaled into the strip that remains instead of being covered by the panel.
export const galleryGap = 56;
export const canvasRightGap = 24;

export function editCanvasGeometry({
    width, height, topInset, bottomInset, leftInset, rightInset,
    galleryX, galleryWidth,
    galleryGap: gap = galleryGap,
    canvasRightGap: edgeGap = canvasRightGap
}) {
    const freeLeft = galleryX + galleryWidth + gap;
    const freeWidth = Math.max(1, width - rightInset - freeLeft - edgeGap);
    const contentWidth = Math.max(1, width - leftInset - rightInset);
    const contentHeight = Math.max(1, height - topInset - bottomInset);
    // No readability floor: a fixed minimum made the scaled desktop overflow
    // the right edge on narrow outputs, where the gallery already leaves very
    // little room. Keep whatever scale actually fits.
    const scale = Math.min(1, freeWidth / contentWidth);
    return {
        freeLeft,
        freeWidth,
        contentWidth,
        contentHeight,
        scale,
        x: freeLeft - scale * leftInset,
        y: topInset + (contentHeight - contentHeight * scale) / 2
            - scale * topInset
    };
}
