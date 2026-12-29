import QtQuick
import qs.Ui as Ui

Ui.Dropdown {
    rowHeight: Math.max(44, theme.body + 20)
    popupRowHeight: rowHeight
    required property var theme
}
