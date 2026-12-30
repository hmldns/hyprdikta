import QtQuick
import QtQuick.Shapes

// Shared vector artwork keeps the toolbar independent of installed icon fonts.
Shape {
    id: glyph
    required property string symbol
    required property color ink
    width: 24
    height: 24
    readonly property var paths: ({
        mic: "M9 5 a3 3 0 0 1 6 0 v7 a3 3 0 0 1 -6 0 Z M5 11 v1 a7 7 0 0 0 14 0 v-1 M12 19 v3 M9 22 h6",
        submit: "M3 3 H11 V11 H3 Z M21 7 V17 H6 M10 13 L6 17 L10 21",
        stop: "M5 5 H19 V19 H5 Z",
        review: "M3 10 a7 7 0 1 0 14 0 a7 7 0 1 0 -14 0 M15 15 L21 21",
        insert: "M4 12 L10 18 L21 6",
        copy: "M8 8 H21 V21 H8 Z M4 15 H3 V3 H15 V4",
        reveal: "M2 12 Q12 -3 22 12 Q12 27 2 12 Z M9 12 a3 3 0 1 1 6 0 a3 3 0 1 1 -6 0",
        target: "M4 8 V4 H8 M16 4 H20 V8 M20 16 V20 H16 M8 20 H4 V16 M9 12 a3 3 0 1 1 6 0 a3 3 0 1 1 -6 0",
        history: "M3 4 V10 H9 M3 10 A9 9 0 1 1 5 18 M12 7 V12 L16 14",
        settings: "M3 7 H7 M12 7 H21 M3 17 H12 M17 17 H21 M7 7 a2.5 2.5 0 1 1 5 0 a2.5 2.5 0 1 1 -5 0 M12 17 a2.5 2.5 0 1 1 5 0 a2.5 2.5 0 1 1 -5 0",
        inserted: "M4 12 L10 18 L21 6",
        submitted: "M20 5 V15 H4 M10 9 L4 15 L10 21",
        pending: "M12 3 a9 9 0 1 1 -0.01 0 M12 7 V12 L16 14",
        partial: "M12 3 a9 9 0 1 1 -0.01 0 Z M12 3 V21 M8 6 V18 M5 9 V15",
        failed: "M12 3 L22 21 H2 Z M12 10 V14 M12 17 V17.3",
        interrupted: "M12 3 a9 9 0 1 1 -0.01 0 M9 9 V15 M15 9 V15",
        cancelled: "M6 6 L18 18 M18 6 L6 18",
        trash: "M3 6 H21 M9 6 V3 H15 V6 M5 6 L6 21 H18 L19 6 M10 10 V17 M14 10 V17",
        again: "M4 5 H16 a5 5 0 0 1 0 10 H4 M9 10 L4 15 L9 20",
        more: "M9 5 L16 12 L9 19",
        close: "M6 6 L18 18 M18 6 L6 18"
    })
    ShapePath {
        fillColor: glyph.symbol === "stop" ? glyph.ink : "transparent"
        strokeColor: glyph.ink
        strokeWidth: 1.9
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathSvg { path: glyph.paths[glyph.symbol] || "" }
    }
}
