import QtQuick
import qs.Ui as Ui

Ui.PanelSlider {
    required property int setting
    signal commit(int amount)
    value: setting
    minimum: 0
    maximum: 90
    integer: true
    step: 5
    height: 44
    Accessible.role: Accessible.Slider
    Accessible.name: "Idle transparency"
    activeFocusOnTab: true
    Keys.onLeftPressed: commit(Math.max(minimum,setting-step))
    Keys.onRightPressed: commit(Math.min(maximum,setting+step))
    onReleased: amount => commit(Math.round(amount))
}
