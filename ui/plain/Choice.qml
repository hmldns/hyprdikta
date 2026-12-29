import QtQuick
import QtQuick.Controls as C
Column {
    id: root
    required property var theme
    property string label
    property string value
    property var options
    signal changed(string value)
    spacing: 4
    Text { text: root.label; color: root.theme.fg; font.pixelSize: root.theme.small }
    C.ComboBox {
        width: parent.width
        height: 44
        model: root.options
        textRole: "label"
        valueRole: "value"
        currentIndex: root.options.findIndex(o => o.value === root.value)
        onActivated: root.changed(currentValue)
    }
}
