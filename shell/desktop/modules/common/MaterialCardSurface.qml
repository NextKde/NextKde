pragma ComponentBehavior: Bound

import QtQuick
import Kos.SurfaceShape 1.0
import "MaterialShapeGeometry.mjs" as ShapeGeom

// Material widgets share the Dock's tonal plate and compositor frost. Only the
// silhouette varies between widgets. Gallery thumbnails never load this surface.
Item {
    id: root

    required property Item blurAnchor
    property real radius: 16
    property color fillColor: AppearanceTokens.surface.widgetFill
    property real fillOpacity: AppearanceTokens.surface.widgetOpacity
    property string shapeType: "roundedRect"

    readonly property string effectiveShape: ShapeGeom.normalizeShape(root.shapeType)
    readonly property bool isPolygon: ShapeGeom.isPolygonShape(root.effectiveShape)
    readonly property bool isCircle: root.effectiveShape === "circle"

    // Only pre-v8 compositors need the window's BackgroundEffect region.
    readonly property var blurRegion: !root.isPolygon ? panel.blurRegion
        : (polygonRegion.active ? polygonRegion : null)

    LiquidGlassPanel {
        id: panel
        // A polygon still uses the panel's protocol and blur settings, but
        // must never publish a visible rectangular backing or paint a second fill.
        visible: !root.isPolygon
        anchors.centerIn: parent
        width: root.isCircle ? Math.max(0, Math.min(root.width, root.height) - 2) : root.width
        height: root.isCircle ? width : root.height
        radius: root.isCircle || root.effectiveShape === "pill"
            ? Math.min(width, height) / 2 : root.radius
        tonalColorOverride: root.fillColor
        tonalOpacity: root.fillOpacity
        materialOpacity: root.blurAnchor.opacity
    }

    MaterialShapeVisual {
        anchors.fill: parent
        visible: root.isPolygon
        shapeType: root.isPolygon ? root.effectiveShape : "roundedRect"
        fillColor: root.fillColor
        fillOpacity: root.fillOpacity
    }

    ShapeBlurRegion {
        id: polygonRegion
        item: root.blurAnchor
        shapeType: root.effectiveShape
        active: root.isPolygon && panel.compositorGlassActive && !panel.continuousBlurSupported
    }

    // SurfaceShape v8 accepts rounded rectangles. Reuse the legacy scanlines
    // in local coordinates so the native bridge applies drag and scale once.
    // Keep the delegates stable when the card moves or changes size.
    Repeater {
        id: strips
        readonly property var bands: {
            if (!root.isPolygon || !panel.compositorGlassActive || !panel.continuousBlurSupported)
                return []
            const points = ShapeGeom.outlinePoints(root.effectiveShape, 0, 0,
                root.width, root.height, polygonRegion.inset)
            return ShapeGeom.scanlineBands(points, polygonRegion.rows).filter(band => band !== null)
        }
        model: bands.length
        delegate: Item {
            id: strip
            required property int index
            readonly property var band: strips.bands[index]
            x: band?.x ?? 0
            y: band?.y ?? 0
            width: band?.width ?? 0
            height: band?.height ?? 0

            SurfaceShape {
                target: strip
                effectType: SurfaceShape.Frosted
                blurSigma: panel.effectiveBlurSigma
                materialOpacity: panel.materialOpacity
            }
        }
    }
}
