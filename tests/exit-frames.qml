    // Inserted into the private test copy of PanelWindow by tests/nested.
    // A lower layer receives clicks inside the widget's transparent footprint.
    PanelWindow {
        visible: app.shown && app.idle && panel.anchors.left && panel.anchors.bottom
        anchors { left: true; bottom: true }
        margins { left:look.margin+100; bottom:look.margin+100 }
        implicitWidth: 44
        implicitHeight: 44
        color: "transparent"
        exclusionMode: ExclusionMode.Normal
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "test-under-widget"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        MouseArea { anchors.fill:parent; onClicked: console.log("Passed through widget") }
    }
    FrameAnimation {
        running: panel.visible
        property int railWidth: 0
        property int layerWidth: 0
        property int layerHeight: 0
        property bool sawFade: false
        property string fixedBar: ""
        onTriggered: {
            if (app.shown && app.idle && panel.progress===1 && !app.expanded && !app.busy) {
                const rect=[panel.width,panel.height,bar.x,bar.y,bar.width,bar.height].join(",")
                if (fixedBar && fixedBar!==rect) console.warn("Toolbar jumped",fixedBar,rect)
                fixedBar=rect
            } else fixedBar=""
            if (!sawFade && app.idle && app.shown && app.faded && bar.opacity<0.95 && bar.opacity>0.35) {
                sawFade=true
                console.log("Checked idle fade")
            }
            // History and More have their own geometry and can stay open after Stop.
            if (app.expanded || app.historyOpen) {
                railWidth=0
            } else if (app.recording && app.prefs.preview==="off" && panel.progress===1) {
                railWidth=bar.width
                layerWidth=panel.implicitWidth
                layerHeight=panel.implicitHeight
            } else if (railWidth && (app.phase==="finishing" || !app.shown)) {
                if (card.visible || bar.width!==railWidth || panel.implicitWidth!==layerWidth
                    || panel.implicitHeight!==layerHeight || bar.opacity>panel.progress+0.001)
                    console.warn("Invalid exit frame", app.phase, panel.progress)
                if (!app.shown && panel.progress<1) console.log("Checked compact exit")
            } else if (!app.recording) railWidth=0
        }
    }
