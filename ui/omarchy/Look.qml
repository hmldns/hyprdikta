import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as O

Scope {
    readonly property color bg: O.Color.popups.background
    readonly property color fg: O.Color.popups.text
    readonly property color accent: O.Color.accent
    readonly property color warn: O.Color.warning
    readonly property color error: O.Color.urgent
    readonly property string family: O.Style.font.family
    readonly property int body: O.Style.font.body
    readonly property int small: O.Style.font.bodySmall
    readonly property int title: O.Style.font.title
    readonly property int gap: O.Style.spacing.controlGap
    readonly property int pad: O.Style.spacing.popupPadding
    readonly property int margin: O.Style.gapsOut
    readonly property int panelPad: O.Style.spacing.panelPadding
    readonly property int narrow: O.Style.space(320)
    readonly property int wide: O.Style.space(520)
    readonly property int form: O.Style.space(380)
    readonly property int formHeight: O.Style.space(560)
    readonly property bool reducedMotion: O.Style.reduceMotion
    FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/current/theme.generation"
        watchChanges: true
        printErrors: false
        onFileChanged: refresh.restart()
    }
    Timer {
        id: refresh
        interval: 75
        onTriggered: {
            O.Color.colorsFile.reload()
            O.Color.shellFile.reload()
            O.Style.refresh()
        }
    }
}
