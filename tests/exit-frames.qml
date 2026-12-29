    // Inserted into the private test copy of PanelWindow by tests/nested.
    FrameAnimation {
        running: panel.visible
        property int railWidth: 0
        property int layerWidth: 0
        property int layerHeight: 0
        property bool sawFade: false
        onTriggered: {
            if (!sawFade && app.idle && app.shown && app.faded && bar.opacity<0.95 && bar.opacity>0.35) {
                sawFade=true
                console.log("Checked idle fade")
            }
            if (app.recording && app.prefs.preview==="off" && panel.progress===1 && !app.expanded) {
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
