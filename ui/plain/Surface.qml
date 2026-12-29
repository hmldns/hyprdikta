import QtQuick
Rectangle {
    SystemPalette { id: pal }
    property bool translucent: true
    color: pal.window
    border.color: pal.highlight
    border.width: 2
    readonly property int borderLeft: 2
    readonly property int borderRight: 2
    readonly property int borderTop: 2
    readonly property int borderBottom: 2
}
