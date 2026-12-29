import QtQuick
import QtQuick.Controls as C
C.Button {
    required property var theme
    property string tooltipText: ""
    C.ToolTip.text: tooltipText
    C.ToolTip.visible: hovered && !!tooltipText
    C.ToolTip.delay: 400
    property bool quiet: false
    flat: quiet
    property bool primary: false
    highlighted: primary
    property bool focusable: false
    focusPolicy: focusable ? Qt.StrongFocus : Qt.NoFocus
    font.family: theme.family
    font.pixelSize: theme.body
    height: Math.max(44, implicitHeight)
    width: Math.max(44, implicitWidth)
}
