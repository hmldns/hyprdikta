import QtQuick
import qs.Commons as O
import qs.Ui as Ui

Ui.BorderSurface {
    property bool translucent: true
    readonly property color bg: O.Color.popups.background
    color: translucent ? Qt.rgba(bg.r, bg.g, bg.b, Math.min(0.95, bg.a)) : bg
    radius: O.Style.cornerRadius
    borderSpec: O.Border.surfaceSpec("popups", "border", O.Color.popups.border, Math.max(1,O.Style.space(2)))
}
