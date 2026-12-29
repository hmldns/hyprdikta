import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    IpcHandler {
        target: "fieldProbe"
        function ready(): bool { return field.activeFocus }
        function select(): void { field.select(5, 8) }
        function result(): string { return field.text }
    }
    FloatingWindow {
        implicitWidth: 420
        implicitHeight: 140
        visible: true
        title: "HyprDikta disposable field"
        color: "#22262c"
        TextInput {
            id: field
            anchors.centerIn: parent
            focus: true
            color: "white"
            font.pixelSize: 22
            text: "left OLD right"
        }
    }
}
