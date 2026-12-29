import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

ShellRoot {
    IpcHandler {
        target: "focusProbe"
        function taps(): int { return panel.taps }
        function close(): void { Qt.quit() }
    }
    PanelWindow {
        id: panel
        property int taps: 0
        implicitWidth: 300
        implicitHeight: 80
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        anchors { left: true; bottom: true }
        margins { left: 16; bottom: 16 }
        WlrLayershell.namespace: "hyprdikta-focus-probe"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        Rectangle {
            anchors.fill: parent
            color: "#e620242c"
            border.color: "#a5d5c1"
            radius: 14
            Column {
                x: 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Text { text: "HyprDikta   /   Focus test"; font.pixelSize: 17; color: "white" }
                Text { text: "Tap count   " + panel.taps; font.pixelSize: 14; color: "#a5d5c1" }
            }
            Rectangle {
                x: 196; y: 12; width: 92; height: 56
                radius: 10
                color: tap.pressed ? "#ffffff" : "#a5d5c1"
                Text { anchors.centerIn: parent; text: "Tap"; color: "#172c28"; font.pixelSize: 17 }
                TapHandler { id: tap; onTapped: panel.taps++ }
            }
        }
    }
}
