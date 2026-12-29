import QtQuick
import Quickshell

Scope {
    SystemPalette { id: palette }
    readonly property color bg: palette.window
    readonly property color fg: palette.windowText
    readonly property color accent: palette.highlight
    readonly property color success: palette.window.hslLightness < 0.5 ? "#86d7a3" : "#17663d"
    readonly property color warn: palette.window.hslLightness < 0.5 ? "#ecc267" : "#875200"
    readonly property color error: fg
    readonly property string family: "monospace"
    readonly property int body: Math.max(12, Qt.application.font.pixelSize)
    readonly property int small: body - 1
    readonly property int title: body + 2
    readonly property int gap: Math.round(8 * body / 12)
    readonly property int pad: Math.round(14 * body / 12)
    readonly property int margin: 2
    readonly property int panelPad: Math.round(18 * body / 12)
    readonly property int wide: Math.round(520 * body / 12)
    readonly property int form: Math.round(380 * body / 12)
    readonly property int formHeight: Math.round(560 * body / 12)
    readonly property bool reducedMotion: true
}
