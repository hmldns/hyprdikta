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
