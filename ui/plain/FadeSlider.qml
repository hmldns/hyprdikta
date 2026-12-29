import QtQuick
import QtQuick.Controls as C

C.Slider {
    required property int setting
    signal commit(int amount)
    readonly property real liveValue: value
    value: setting
    from: 0
    to: 90
    stepSize: 1
    height: 44
    Accessible.name: "Idle transparency"
    onMoved: if (!pressed) commit(Math.round(value))
    onPressedChanged: if (!pressed) commit(Math.round(value))
}
