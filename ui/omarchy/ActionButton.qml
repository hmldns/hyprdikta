import QtQuick
import qs.Ui as Ui

Ui.Button {
    property bool primary: false
    property bool quiet: false
    bordered: !primary && !quiet
    selected: primary
    foreground: primary ? accent : theme.fg
    opacity: enabled ? 1 : 0.5
    required property var theme
    height: Math.max(44, implicitHeight)
    width: Math.max(44, Math.ceil(implicitWidth))
}
