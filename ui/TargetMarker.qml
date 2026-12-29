import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// Presentation only. Never use the icon or its geometry to authorize a write.
PanelWindow {
    id: marker
    required property string address
    required property int targetPid
    required property string stableId
    required property bool held
    required property var theme
    required property bool dockLeft
    required property bool dockTop
    readonly property int iconSize: 18
    readonly property int inset: 3

    readonly property var clients: Hyprland.toplevels.values.map(t => t.lastIpcObject)
    readonly property var client: address ? clients.find(c =>
        c.address === "0x" + address && c.pid === targetPid &&
        (!stableId || String(c.stableId) === stableId)) : null
    readonly property var output: client ? Hyprland.monitors.values.find(m => m.id === client.monitor) : null
    readonly property var display: output ? Quickshell.screens.find(s => s.name === output.name) : null
    readonly property bool showIcon: {
        const c = client
        if (!display || !c?.mapped || c.hidden || !c.at || !c.size ||
            c.workspace?.id !== output.activeWorkspace?.id || Math.min(...c.size) < iconSize + 2 * inset)
            return false
        // A layer cannot be clipped by a window above it. Hide ambiguous overlaps.
        return !clients.some(o => o.address !== c.address && o.mapped && !o.hidden &&
            o.monitor === c.monitor && (o.pinned || o.workspace?.id === c.workspace.id) &&
            o.at && o.size && (o.floating || o.fullscreen || c.floating || c.fullscreen) &&
            o.at[0] < c.at[0]+c.size[0] && o.at[0]+o.size[0] > c.at[0] &&
            o.at[1] < c.at[1]+c.size[1] && o.at[1]+o.size[1] > c.at[1] &&
            (o.fullscreen || (o.floating && !c.floating) || o.focusHistoryID < c.focusHistoryID))
    }
    onAddressChanged: if (address) Hyprland.refreshToplevels()
    Timer {
        interval: 180
        repeat: true
        running: !!marker.address
        onTriggered: Hyprland.refreshToplevels()
    }
    visible: showIcon
    screen: display || Quickshell.screens[0]
    color: "transparent"
    anchors { left: true; top: true; right: true; bottom: true }
    mask: Region {}
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "hyprdikta-target"

    readonly property string bounds: visible ? [icon.x, icon.y, icon.width, icon.height].join(",") : ""
    Canvas {
        id: icon
        width: marker.iconSize; height: width
        x: marker.showIcon ? marker.client.at[0] - marker.output.x +
            (marker.dockLeft ? marker.client.size[0] - width - marker.inset : marker.inset) : 0
        y: marker.showIcon ? marker.client.at[1] - marker.output.y +
            (marker.dockTop ? marker.client.size[1] - height - marker.inset : marker.inset) : 0
        readonly property color tint: marker.held ? marker.theme.warn : marker.theme.accent
        onTintChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.save()
            ctx.scale(width / 30, height / 30)
            ctx.lineCap = "round"
            // Thin contrast stroke keeps the glyph readable over light content.
            for (const shadow of [true, false]) {
                ctx.strokeStyle = shadow ? "#9920352c" : tint
                ctx.lineWidth = shadow ? 11 : 8
                ctx.beginPath()
                ctx.moveTo(15, 7)
                ctx.lineTo(15, 14)
                ctx.stroke()
                ctx.lineWidth = shadow ? 5 : 2.5
                ctx.beginPath()
                ctx.moveTo(6, 13)
                ctx.arc(15, 13, 9, Math.PI, 0, true)
                ctx.moveTo(15, 22)
                ctx.lineTo(15, 26)
                ctx.moveTo(11, 26)
                ctx.lineTo(19, 26)
                ctx.stroke()
            }
            ctx.restore()
        }
        opacity: 0.95
        SequentialAnimation on opacity {
            running: marker.visible && !marker.theme.reducedMotion
            loops: Animation.Infinite
            NumberAnimation { from: 0.95; to: 0.48; duration: 820; easing.type: Easing.InOutSine }
            NumberAnimation { from: 0.48; to: 0.95; duration: 820; easing.type: Easing.InOutSine }
        }
    }
}
