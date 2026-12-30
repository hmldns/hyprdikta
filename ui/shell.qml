import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

ShellRoot {
    id: app
    Look { id: look }
    property var snapshot: null
    property var languages: []
    property var prefs: ({language:"en", immediate:true, insertion:"live", keepOpen:false, preview:"off", speechIndicator:true, dock:"bottom-left", swipe:true, fadeIdle:true, transparency:70, fadeDelay:2})
    property int serial: 0
    readonly property var candidate: Hyprland.activeToplevel?.lastIpcObject
    // Quickshell may have no active toplevel until the first focus event.
    // Until then the service has already queried the active window at Start.
    // Stop & Enter independently rechecks it before accepting the command.
    property bool seenFocusEvent: false
    readonly property bool terminalFocused: !!target?.terminal && location === "here"
        && (candidate?.address ? candidate.address === "0x"+target.address : !seenFocusEvent)
    readonly property string candidateName: candidate?.class || "Focus a window"
    property bool shown: false
    // History replaces the side card without changing the toolbar's label preference.
    property bool expanded: false
    property bool historyOpen: false
    readonly property bool moreOpen: expanded && !historyOpen
    onIdleChanged: if (!idle) historyOpen=false
    onReadyChanged: if (!ready) historyOpen=false
    property bool revealed: false
    property bool copied: false
    property string problem: ""
    readonly property var session: snapshot?.session ?? ({id:0, phase:"idle", partial:"", pending:"", sent:"", error:""})
    readonly property var target: snapshot?.target ?? null
    readonly property string phase: session.phase
    readonly property string location: snapshot?.location ?? "unavailable"
    readonly property bool ready: socket.connected && snapshot !== null
    readonly property bool recording: phase === "recording"
    readonly property bool paused: phase === "paused"
    function inRun(value) {
        return ["recording","pausing","paused","resuming"].includes(value)
    }
    function togglePause() {
        if (recording) send("pause")
        else if (paused) send("resume")
    }
    readonly property bool hasWords: !!(session.sent.trim() || session.pending.trim() || session.partial.trim())
    // Remember the actual recording layout. Submission disarms delivery before
    // the result arrives, and preferences may have changed in the meantime.
    property var recordedLayout: null
    readonly property bool idle: phase === "sent" || phase === "idle"
    readonly property bool busy: phase === "starting" || phase === "finishing" || phase === "submitting"
    readonly property bool closed: location === "closed" || location === "blocked"
    readonly property bool away: location !== "here"
    readonly property bool held: !session.armed || away || (recording && session.insertion === "on-stop")
    readonly property string issue: problem || session.error || snapshot?.notice || (snapshot?.historyFailed ? "History storage failed. Keep a copy before closing." : "")
    readonly property bool showWords: prefs.preview !== "off" || revealed
    readonly property bool full: expanded || prefs.preview === "full"
    readonly property bool canReturn: !idle && !!target && location==="away"
    readonly property bool focused: idle ? !!candidate?.address : !!target && location==="here"
    readonly property string status: {
        if (!ready) return "Connecting…"
        if (phase === "error") return "Check dictation"
        if (phase === "sent") return "Sent"
        if (phase === "waiting") return "Waiting for terminal"
        if (phase === "review") return "Ready to review"
        if (phase === "starting") return "Starting microphone…"
        if (phase === "pausing") return "Pausing…"
        if (paused) return "Paused"
        if (phase === "resuming") return "Resuming…"
        if (phase === "finishing") return "Finishing…"
        if (phase === "submitting") return "Sending Enter…"
        if (recording && session.insertion === "on-stop") return "Recording · Insert on Stop"
        if (recording) return "Recording · " + (session.armed ? (away ? "Waiting" : "Live") : "Review")
        return "Ready"
    }

    // Measure from the first audio block. The refresh interval never counts as elapsed time.
    property double captureStart: 0
    property double activeMs: 0
    property int elapsed: 0
    property var levels: []
    Timer {
        interval: 250
        repeat: true
        running: app.recording
        onTriggered: app.elapsed=Math.max(0,Math.floor((Date.now()-app.captureStart)/1000))
    }

    // Idle means no interaction with the controls. Speech events and timer
    // ticks must not restart the fade. Keep pending decisions fully legible.
    property bool faded: false
    readonly property bool canFade: prefs.fadeIdle && shown && ready && !expanded && !historyOpen
        && !settingsWindow.visible && !issue && (idle || recording)
    function wakeToolbar() {
        inactivity.stop()
        if (!shown || panel.outgoing) return
        faded=false
        if (canFade) inactivity.restart()
    }
    onCanFadeChanged: wakeToolbar()
    onLocationChanged: wakeToolbar()
    onRecordingChanged: {
        if (recording) {
            if (recordedLayout?.id!==session.id) {
                recordedLayout={id:session.id, armed:session.armed}
                activeMs=0
                elapsed=0
            }
            captureStart=Date.now()-activeMs
            levels=[]
        } else if (phase==="pausing") {
            activeMs=Math.max(0,Date.now()-captureStart)
            elapsed=Math.floor(activeMs/1000)
            levels=[]
        }
        wakeToolbar()
    }
    Timer {
        id: inactivity
        interval: Math.max(1, Math.min(30,app.prefs.fadeDelay))*1000
        onTriggered: if (app.canFade) app.faded=true
    }
    function panelTapped() {
        wakeToolbar()
        if (target && !idle) {
            afterTap.sessionId=session.id
            afterTap.restart()
        }
    }
    component Activity: Item {
        anchors.fill: parent
        HoverHandler {
            onHoveredChanged: app.wakeToolbar()
            onPointChanged: app.wakeToolbar()
        }
        TapHandler {
            gesturePolicy: TapHandler.DragThreshold
            onPressedChanged: if (pressed) app.wakeToolbar(); else app.panelTapped()
        }
    }

    function send(action, settings, history) {
        if (!ready) return
        const msg = {version:1, id:session.id, request:++serial, action:action}
        if (action==="start") msg.meter=true
        if (settings) msg.settings=settings
        if (history) msg.history=history
        socket.write(JSON.stringify(msg)+"\n")
        socket.flush()
    }
    function update(key,value) {
        if (!ready) return
        const next=Object.assign({},prefs)
        next[key]=value
        prefs=next
        if (key === "preview") revealed=false
        send("configure",next)
    }
    function clearView() {
        expanded=false
        historyOpen=false
        revealed=false
        copied=false
        problem=""
    }
    onShownChanged: if (shown) {
        panel.outgoing=null
        wakeToolbar()
    }
    function start() {
        if (!ready || !idle || settingsWindow.visible) return
        clearView()
        // The service binds the foreground destination before showing this panel.
        send("start")
    }
    function activate() {
        if (settingsWindow.visible) return
        if (!ready) { shown=true; problem="Service unavailable. Check hyprdikta status."; return }
        if (inRun(phase)) send("stop")
        else if (idle && prefs.immediate) start()
        else shown=true
    }
    function resetError() {
        if (!ready || phase!=="error") return
        // Cancel clears the failed session without closing the panel or
        // starting another recording. Preserve the user's More/Less choice.
        revealed=false
        copied=false
        problem=""
        send("cancel")
    }
    function dismiss() {
        panel.freeze()
        if (ready) send("cancel")
        shown=false
    }
    function receive(line) {
        const next=JSON.parse(line)
        if (next.version!==1) return
        if (next.level!==undefined) {
            if (recording && next.id===session.id)
                levels=levels.slice(1-wave.count).concat(next.level)
            return
        }
        if (snapshot && next.sequence<=snapshot.sequence) return
        const prev=phase
        // Keep the service state current while the last visible layout slides out.
        if (next.session.phase==="finishing" || next.session.phase==="submitting" || (next.session.phase==="sent" && prev!=="sent"))
            panel.freeze()
        else if (shown && next.session.phase!=="idle")
            panel.outgoing=null
        if (next.history) {
            historyPane.receive(next.history,next.request)
            delete next.history
        }
        if (next.languages) languages=next.languages
        snapshot=next
        if (next.request>=serial) prefs=next.settings
        if (prev!==phase) {
            if (phase==="sent") {
                shown=historyOpen || prefs.keepOpen || !!next.historyFailed
                if (historyOpen) {
                    panel.outgoing=null
                    historyPane.recordingFinished()
                } else if (shown) {
                    panel.outgoing=null
                    clearView()
                } else send("cancel")
            } else if (!idle) {
                if (phase==="error") historyOpen=false
                shown=true
            }
        }
    }
    Socket {
        id: socket
        path: Quickshell.env("XDG_RUNTIME_DIR")+"/hyprdikta/v1.sock"
        connected: true
        parser: SplitParser { onRead: data=>app.receive(data) }
        onConnectionStateChanged: if (!connected) {
            if (app.snapshot && !app.idle) {
                app.problem="Service disconnected. Check the destination before starting again."
                app.shown=true
            }
            panel.outgoing=null
            app.recordedLayout=null
            app.snapshot=null
            app.serial=0
        }
    }
    Timer {
        interval: 500
        running: !socket.connected
        repeat: true
        onTriggered: socket.connected=true
    }
    Process { id: bindKey; command: [Quickshell.shellPath("hotkey"),"attach"] }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "activewindowv2") app.seenFocusEvent=true
            if (event.name === "configreloaded" && Quickshell.env("HYPRDIKTA_BIND") === "1") bindKey.running=true
            if (app.target && !app.idle && ["activewindowv2","closewindow","workspacev2"].includes(event.name))
                check.restart()
        }
    }
    Timer { id: check; interval: 50; onTriggered: app.send("check") }
    // A layer tap may briefly clear the active toplevel. Recheck after
    // release even when no further focus or recognition event arrives.
    Timer {
        id: afterTap
        property double sessionId: 0
        interval: 160
        onTriggered: {
            if (app.session.id!==sessionId || !app.shown || app.idle || !app.target) return
            Hyprland.refreshToplevels()
            app.send("check")
        }
    }
    GlobalShortcut {
        appid: "hyprdikta"
        name: "activate"
        description: "Start or finish local dictation"
        onPressed: app.activate()
    }
    IpcHandler {
        target: "dictation"
        function activate(): void { app.activate() }
        function openPanel(): void { app.shown=true }
        function history(): void {
            settingsWindow.visible=false
            app.shown=true
            app.historyOpen=true
        }
        function settings(): void { settingsWindow.visible=true }
        function status(): string { return app.ready ? app.phase : "offline" }
        function metrics(): string {
            return JSON.stringify({phase:app.phase, shown:app.shown, settings:settingsWindow.visible,
                location:app.location, marker:marker.bounds, sent:app.session.sent.length,
                canReset:resetKey.visible && resetKey.enabled, resetX:resetKey.mapToItem(null,resetKey.width/2,22).x, resetY:resetKey.mapToItem(null,resetKey.width/2,22).y,
                canRecord:recordKey.visible && recordKey.enabled, canStop:stopKey.visible && stopKey.enabled, submitVisible:submitKey.visible,
                waveform:wave.visible && app.recording, waveformInk:String(wave.ink),
                signalPeak:wave.visible ? Math.max(0,...app.levels) : 0,
                toolbarOpacity:bar.opacity, fadeIdle:app.prefs.fadeIdle, fadeDelay:app.prefs.fadeDelay,
                transparency:app.prefs.transparency, canSubmit:submitKey.enabled, submitX:submitKey.mapToItem(null,22,22).x, submitY:submitKey.mapToItem(null,22,22).y,
                enterSkipped:app.session.error.startsWith("Enter skipped"), seconds:app.elapsed, timer:clockLabel.visible, canReturn:returnKey.enabled, targetInk:String(returnKey.tint),
                returnX:returnKey.mapToItem(null,22,22).x, returnY:returnKey.mapToItem(null,22,22).y,
                insertion:app.session.insertion, previewMode:app.prefs.preview, rolling:ticker.visible, indicator:ticker.visible ? panel.signalState : "off",
                sideTranscript:transcript.visible, cardOpen:card.visible, lineSize:line.font.pixelSize,
                lineX:ticker.mapToItem(wave,0,0).x, lineY:ticker.mapToItem(wave,0,0).y,
                lineWidth:ticker.width, waveWidth:wave.width, waveHeight:wave.height,
                moreX:moreKey.mapToItem(null,22,22).x, moreY:moreKey.mapToItem(null,22,22).y,
                hideX:hidePreview.mapToItem(null,22,22).x, hideY:hidePreview.mapToItem(null,22,22).y,
                queued:app.session.pending.length, partial:app.session.partial.length,
                historyOpen:app.historyOpen, language:app.prefs.language, dock:app.prefs.dock, expanded:app.expanded, preview:transcript.visible, panelWidth:panel.width, panelHeight:panel.height,
                barWidth:bar.width, barHeight:bar.height, cardWidth:card.visible ? card.width : 0, bodySize:look.body})
        }
        function stop(): void { app.send("stop") }
        function hold(): void { app.send(app.phase==="waiting" ? "review" : "stop-only") }
        function cancel(): void { app.dismiss() }
    }

    Preferences {
        id: settingsWindow
        theme: look
        settings: app.prefs
        languages: app.languages
        notice: app.snapshot?.notice || ""
        onChange: (key,value)=>app.update(key,value)
        onVisibleChanged: if (visible) app.historyOpen=false
    }

    TargetMarker {
        id: marker
        theme: look
        address: app.recording && !app.closed ? app.target?.address || "" : ""
        targetPid: app.target?.pid || 0
        stableId: app.target?.stableId || ""
        held: app.held
        dockLeft: panel.anchors.left
        dockTop: panel.anchors.top
    }

    // This small activation surface is separate from the click-through marker.
    PanelWindow {
        id: edge
        visible: app.ready && app.prefs.swipe && app.idle && !app.shown && !settingsWindow.visible
        anchors { bottom:true; left:true }
        implicitWidth: 64
        implicitHeight: 10
        color:"transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "hyprdikta-edge"
        MultiPointTouchArea {
            anchors.fill: parent
            mouseEnabled: false
            property bool armed:false
            onPressed: points => armed=!armed && points.length===1
            onUpdated: points => {
                if (points.length!==1 || Math.abs(points[0].x-points[0].startX)>36) armed=false
                if (armed && points[0].startY-points[0].y>=36) {
                    armed=false
                    app.activate()
                }
            }
            onReleased: armed=false
            onCanceled: armed=false
        }
    }

    component Label: Text {
        textFormat: Text.PlainText
        color: look.fg
        font.family: look.family
        font.pixelSize: look.body
        wrapMode: Text.Wrap
    }
    component Key: ActionButton {
        id: key
        onClicked: app.panelTapped()
        required property string label
        required property string symbol
        property color tint: primary ? look.accent : look.fg
        theme: look
        text: ""
        tooltipText: app.expanded ? "" : label
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: if (enabled) clicked()
        width: controls.width
        height: panel.hit
        Glyph {
            id: actionGlyph
            anchors.left: parent.left
            anchors.leftMargin: (panel.hit-width)/2
            anchors.verticalCenter: parent.verticalCenter
            symbol: key.symbol
            SequentialAnimation on opacity {
                running: key.symbol==="stop" && app.recording && !look.reducedMotion
                loops: Animation.Infinite
                NumberAnimation { from: 1; to: 0.42; duration: 620; easing.type: Easing.InOutSine }
                NumberAnimation { from: 0.42; to: 1; duration: 620; easing.type: Easing.InOutSine }
                onRunningChanged: if (!running) actionGlyph.opacity=1
            }
            ink: key.tint
            rotation: key.symbol === "more" && app.moreOpen === panel.anchors.left ? 180 : 0
        }
        Label {
            visible: app.expanded
            anchors.left: parent.left
            anchors.leftMargin: panel.hit
            anchors.right: parent.right
            anchors.rightMargin: panel.pad
            anchors.verticalCenter: parent.verticalCenter
            text: key.label
            color: key.tint
            wrapMode: Text.NoWrap
            elide: Text.ElideRight
        }
    }
    PanelWindow {
        id: panel
        // Finish/cancel can reset the service before the exit animation ends.
        // Preserve only the presentation. Input and delivery use live state.
        property var outgoing: null
        readonly property var view: outgoing?.session ?? app.session
        onOutgoingChanged: if (!outgoing && app.shown) app.wakeToolbar()
        // The layer may be remapped before Qt polishes the new set of rows.
        readonly property string layoutPhase: view.phase
        onLayoutPhaseChanged: Qt.callLater(() => controls.forceLayout())
        readonly property bool atRest: layoutPhase==="idle" || layoutPhase==="sent"
        readonly property bool capturing: app.inRun(view.phase)
        readonly property bool failed: view.phase==="error"
        readonly property bool stopped: failed && app.recordedLayout?.id===view.id
        readonly property bool reviewing: view.phase==="review" || failed
        readonly property bool hasDraft: !!(view.pending || view.partial)
        readonly property bool rolling: capturing && app.prefs.speechIndicator
        // Sound level, recognized words and delivery are independent signals.
        readonly property string signalState: view.partial.trim() ? "provisional"
            : view.pending ? "queued" : view.sent ? "sent" : "listening"
        readonly property string recent: {
            if (!rolling) return ""
            if (signalState==="listening") return "· · ·"
            if (signalState==="sent") return "✓"
            // Trim in chunks so new words keep advancing the measured width
            // even with a monospace font in long sessions.
            const keep=96+(view.pending.length+view.partial.length)%96
            return (view.pending.slice(-keep)+view.partial.slice(-keep)).slice(-keep).trim()
        }
        readonly property bool hasText: app.showWords && !!(view.pending || view.partial || (app.full && view.sent))
        function freeze() {
            if (app.shown && !outgoing)
                outgoing={session:app.session}
        }
        onVisibleChanged: if (!visible && !app.shown) {
            outgoing=null
            app.clearView()
        }
        // Animate both surfaces together. Do not restart the slide for a new word.
        property real progress: app.shown ? 1 : 0
        Behavior on progress {
            enabled: !look.reducedMotion
            NumberAnimation {
                duration: app.shown ? 180 : 140
                easing.type: app.shown ? Easing.OutCubic : Easing.InCubic
            }
        }
        visible: app.shown || progress>0
        function dockY(itemHeight) {
            return anchors.top ? (progress-1)*itemHeight : height-progress*itemHeight
        }
        readonly property int hit: Math.max(44, look.body * 3)
        readonly property int pad: Math.ceil(look.pad / 3)
        readonly property bool details: app.expanded || app.historyOpen || panel.hasText || !!app.issue || !app.ready
            || (app.phase==="starting" && app.showWords) || app.copied || (settingsWindow.visible && panel.atRest)
        // Hyprland can animate a resized layer, moving the toolbar along with
        // the card. Reserve the maximum layout once and mask unused space.
        implicitWidth: Math.min(screen.width-2*look.margin, look.wide)
        implicitHeight: Math.min(screen.height-48, look.formHeight)
        readonly property int labelWidth: look.body*11
        readonly property int compactRail: hit + 2*pad + bar.borderLeft + bar.borderRight
        readonly property int rail: compactRail + (app.expanded ? labelWidth : 0)
        anchors {
            left: app.prefs.dock.endsWith("left")
            right: !app.prefs.dock.endsWith("left")
            bottom: app.prefs.dock.startsWith("bottom")
            top: !app.prefs.dock.startsWith("bottom")
        }
        margins { left:look.margin; right:look.margin; top:look.margin; bottom:look.margin }
        exclusionMode: ExclusionMode.Normal
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "hyprdikta-widget"
        color:"transparent"
        // Leave the space above or below the transcript available to the target.
        mask: Region {
            Region { item: app.shown ? bar : null }
            Region { item: app.shown && panel.details ? card : null }
        }
        Surface {
            id: bar
            property real idleOpacity: app.faded ? 1-Math.min(90,app.prefs.transparency)/100 : 1
            opacity: idleOpacity*(app.shown ? 1 : panel.progress)
            layer.enabled: opacity<1
            Behavior on idleOpacity {
                enabled: !look.reducedMotion
                NumberAnimation { duration: app.faded ? 1100 : 70; easing.type: Easing.InOutQuad }
            }
            Activity {}
            x: panel.anchors.left ? 0 : panel.width-width
            y: panel.dockY(height)
            width: panel.rail
            implicitHeight: controls.implicitHeight + 2*panel.pad + borderTop + borderBottom
            height: Math.min(panel.height, implicitHeight)
            Flickable {
                id: actions
                onMovementStarted: app.wakeToolbar()
                anchors.fill: parent
                anchors.leftMargin: panel.pad+bar.borderLeft
                anchors.rightMargin: panel.pad+bar.borderRight
                anchors.topMargin: panel.pad+bar.borderTop
                anchors.bottomMargin: panel.pad+bar.borderBottom
                contentHeight: controls.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                Column {
                    id: controls
                    width: actions.width
                    spacing: Math.ceil(look.gap / 3)
                    Column {
                        id: timerArea
                        visible: panel.capturing || panel.stopped
                        width: panel.hit
                        spacing: controls.spacing
                        bottomPadding: Math.max(0,44-clockLabel.height-wave.height-spacing
                            -(app.prefs.speechIndicator ? ticker.height+spacing : 0))
                        Accessible.role: Accessible.Button
                        Accessible.name: app.paused ? "Resume dictation" : "Pause dictation"
                        Accessible.onPressAction: app.togglePause()
                        TapHandler {
                            enabled: app.recording || app.paused
                            onTapped: app.togglePause()
                        }
                        Label {
                            id: clockLabel
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: String(Math.floor(app.elapsed/60)).padStart(2,"0")+":"+String(app.elapsed%60).padStart(2,"0")
                            font.pixelSize: look.small
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 8
                            wrapMode: Text.NoWrap
                            opacity: panel.stopped ? 0.65 : 1
                            color: app.paused ? look.warn : look.fg
                            Accessible.name: (panel.stopped ? "Stopped at " : app.paused ? "Paused at " : "Recording time ")+text
                        }
                        Item {
                            id: wave
                            visible: panel.capturing
                            width: parent.width
                            height: 9
                            readonly property int count: 11
                            readonly property color ink: app.held ? look.warn : look.success
                            Accessible.role: Accessible.Indicator
                            Accessible.name: app.paused ? "Microphone paused" : app.held ? "Microphone · insert held" : "Microphone · live"
                            Row {
                                anchors.centerIn: parent
                                visible: app.paused
                                spacing: 3
                                Repeater {
                                    model: 2
                                    Rectangle { width: 3; height: wave.height; color: look.warn }
                                }
                            }
                            Repeater {
                                model: app.paused ? 0 : wave.count
                                Rectangle {
                                    required property int index
                                    readonly property real level: app.levels[index+app.levels.length-wave.count] ?? 0
                                    x: Math.round((wave.width-(wave.count*4-2))/2)+index*4
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 2
                                    height: 2+Math.round((wave.height-2)*level/100)
                                    radius: 1
                                    color: wave.ink
                                    opacity: level>0 ? 1 : 0.45
                                    Behavior on height {
                                        enabled: !look.reducedMotion
                                        NumberAnimation { duration: 70; easing.type: Easing.OutQuad }
                                    }
                                }
                            }
                        }
                        // Reserve the meter space after an error without
                        // implying that the microphone is still active.
                        Item {
                            visible: panel.stopped
                            width: parent.width
                            height: wave.height+(app.prefs.speechIndicator ? controls.spacing+ticker.height : 0)
                        }
                        // Keep this row in the same column as the meter, even
                        // before the first word and while toggling More/Less.
                        Item {
                            id: ticker
                            visible: panel.rolling
                            width: parent.width
                            height: line.font.pixelSize+4
                            clip: true
                            Label {
                                id: line
                                text: app.paused && panel.signalState==="listening" ? "" : panel.recent
                                font.bold: panel.signalState==="sent"
                                color: panel.signalState==="sent" ? look.success
                                    : panel.signalState==="listening" ? look.fg : look.warn
                                Accessible.name: panel.signalState==="sent" ? "All words sent"
                                    : panel.signalState==="listening" ? "Listening for words"
                                    : panel.signalState==="queued" ? "Waiting to insert" : "Recognizing speech"
                                font.pixelSize: Math.max(9,Math.round(look.body*0.72))
                                wrapMode: Text.NoWrap
                                anchors.verticalCenter: parent.verticalCenter
                                readonly property real space: ticker.width-implicitWidth
                                x: Math.round(space<0 ? space : space/2)
                                Behavior on x {
                                    enabled: !look.reducedMotion && line.visible && !panel.outgoing && panel.signalState!=="sent"
                                        && Math.abs(line.x-targetValue)<ticker.width*3
                                    NumberAnimation { duration: 230; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                    }
                    Key {
                        id: recordKey
                        visible: panel.atRest || (panel.failed && !panel.stopped)
                        primary:true
                        enabled: panel.atRest && app.ready && !settingsWindow.visible
                        symbol: "mic"
                        label: "Record"
                        onClicked: app.start()
                    }
                    Key {
                        id: stopKey
                        visible: panel.capturing || panel.stopped
                        enabled: app.inRun(app.phase)
                        symbol: "stop"
                        label: panel.view.armed ? "Stop & insert" : "Stop"
                        primary:true
                        onClicked: app.send("stop")
                    }
                    Key {
                        id: submitKey
                        visible: panel.capturing ? panel.view.armed : panel.stopped && app.recordedLayout.armed
                        enabled: visible && (app.recording || app.paused) && app.hasWords && !settingsWindow.visible && app.terminalFocused
                        symbol: "submit"
                        label: app.recording && !app.hasWords && !app.expanded ? "Waiting for speech" : "Stop & Enter"
                        onClicked: if (enabled) app.send("stop-enter")
                    }
                    Key {
                        visible: panel.view.phase==="waiting"
                        symbol: "review"
                        label: "Review instead"
                        onClicked: app.send("review")
                    }
                    Key {
                        visible: panel.view.phase==="review"
                        enabled: !app.away && app.showWords
                        primary:true
                        symbol: "insert"
                        label: panel.view.sent ? "Insert remaining" : "Insert"
                        onClicked: app.send("insert")
                    }
                    Key {
                        visible: !app.showWords && panel.reviewing && !!(panel.view.pending || panel.view.partial)
                        symbol: "reveal"
                        label: "Reveal"
                        onClicked: app.revealed=true
                    }
                    Key {
                        visible: panel.reviewing && app.showWords && !!(panel.view.pending || panel.view.partial)
                        symbol: "copy"
                        label: "Copy"
                        onClicked: {
                            Quickshell.clipboardText=app.session.pending+app.session.partial
                            app.copied=true
                        }
                    }
                    Key {
                        id: returnKey
                        symbol: "target"
                        enabled: app.canReturn
                        opacity: app.focused || enabled ? 1 : 0.45
                        tint: enabled ? look.warn : app.focused ? look.success : look.fg
                        label: enabled ? "Go to" : app.focused ? "Focused" : "No target"
                        onClicked: if (enabled) app.send("go-to")
                    }
                    Key {
                        id: historyKey
                        symbol: "history"
                        label: "History"
                        enabled: app.ready && !settingsWindow.visible
                        primary: app.historyOpen
                        onClicked: app.historyOpen=!app.historyOpen
                    }
                    Key {
                        id: moreKey
                        symbol: "more"
                        label: app.moreOpen ? "Less" : "More"
                        onClicked: {
                            app.expanded=!app.moreOpen
                            app.historyOpen=false
                        }
                    }
                    Key {
                        symbol: "close"
                        label: panel.atRest ? "Close" : panel.capturing || app.busy ? "Cancel" : "Discard"
                        onClicked: app.dismiss()
                    }
                }
            }
        }
        Surface {
            id: card
            Activity {}
            visible: panel.details
            property real reveal: panel.details ? 1 : 0
            Behavior on reveal {
                enabled: !look.reducedMotion
                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
            }
            opacity: reveal*(app.shown ? 1 : panel.progress)
            x: panel.anchors.left ? bar.width+look.gap*reveal : bar.x-width-look.gap*reveal
            y: panel.dockY(height)
            readonly property int preferredWidth: app.expanded || app.historyOpen
                ? look.wide-panel.compactRail-panel.labelWidth-look.gap
                : look.body*16
            width: Math.max(0,Math.min(preferredWidth,panel.width-bar.width-look.gap))
            implicitHeight: app.historyOpen ? Math.min(panel.screen.height-56,look.formHeight,historyPane.implicitHeight+2*panel.pad+borderTop+borderBottom)
                : content.implicitHeight + 2*panel.pad + borderTop + borderBottom
            height: Math.min(panel.height, implicitHeight)
            HistoryPane {
                id: historyPane
                anchors.fill: parent
                anchors.margins: panel.pad+Math.max(card.borderLeft,card.borderTop)
                visible: app.historyOpen && app.shown
                theme: look
                idle: app.idle
                destination: app.candidate?.address || ""
                appName: app.candidateName
                onRequest: payload=>{
                    app.send("history",null,payload)
                    historyPane.serial=app.serial
                }
                onClose: app.historyOpen=false
            }
            Flickable {
                id: page
                visible: !app.historyOpen
                anchors.fill: parent
                anchors.leftMargin: panel.pad+card.borderLeft
                anchors.rightMargin: panel.pad+card.borderRight
                anchors.topMargin: panel.pad+card.borderTop
                anchors.bottomMargin: panel.pad+card.borderBottom
                contentHeight: content.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip:true
                Column {
                    id: content
                    width: page.width
                    spacing: app.expanded ? look.gap : panel.pad
                    ActionButton {
                        id: settingsKey
                        visible: app.moreOpen && !settingsWindow.visible
                        theme: look
                        width: parent.width
                        text: "Settings"
                        onClicked: settingsWindow.visible=true
                    }
                    Label {
                        visible: app.expanded || app.phase==="starting" || !app.ready || (settingsWindow.visible && panel.atRest)
                        width: parent.width
                        color: app.issue ? look.error : app.held && !panel.atRest ? look.warn : look.accent
                        font.pixelSize: look.small
                        text: settingsWindow.visible && panel.atRest ? "Close Settings to record"
                            : app.status + (app.expanded ? " · "+app.prefs.language.toUpperCase() : "")
                    }
                    Label {
                        visible: app.expanded && (!!app.target || panel.atRest)
                        width: parent.width
                        font.pixelSize: app.expanded ? look.body : look.small
                        elide: Text.ElideMiddle
                        wrapMode: Text.NoWrap
                        maximumLineCount: 1
                        text: app.target && !panel.atRest ? (app.target.app || "Window")+" · WS "+(app.target.workspace || "–") : app.candidateName
                    }
                    Label {
                        visible: !!app.issue
                        width: parent.width
                        color: look.error
                        text: app.expanded ? app.issue : app.issue.split(".")[0]+"."
                    }
                    ActionButton {
                        visible: app.expanded && app.phase==="sent" && !!app.snapshot?.historyFailed && !!app.session.sent
                        theme: look
                        width: parent.width
                        text: "Copy last dictation"
                        onClicked: {
                            Quickshell.clipboardText=app.session.sent
                            app.copied=true
                        }
                    }
                    ActionButton {
                        id: resetKey
                        theme: look
                        visible: app.phase==="error"
                        enabled: visible && app.ready
                        width: parent.width
                        text: panel.hasDraft ? "Discard & reset" : "Reset"
                        primary: !panel.hasDraft
                        Accessible.name: text
                        onClicked: app.resetError()
                    }
                    Label {
                        visible: app.expanded && app.recording && !panel.view.partial && !panel.view.pending && app.showWords
                        text: panel.view.sent ? "Sent · Listening…" : "Listening…"
                        color: look.accent
                    }
                    Item {
                        visible: panel.hasText
                        width: parent.width
                        height: Math.max(hidePreview.height,transcript.height)
                        Flickable {
                            id: transcript
                            visible: panel.hasText
                            width: Math.max(0,parent.width-hidePreview.width)
                            anchors.verticalCenter: parent.verticalCenter
                            height: Math.min(words.implicitHeight, app.expanded ? Math.round(panel.screen.height*0.32) : Math.ceil(look.body*3.2))
                            clip:true
                            contentHeight: words.implicitHeight
                            boundsBehavior: Flickable.StopAtBounds
                            flickableDirection: Flickable.VerticalFlick
                            property bool followLatest: true
                            function alignLatest() {
                                if (followLatest && !moving) contentY=Math.max(0,contentHeight-height)
                            }
                            onMovementStarted: { followLatest=false; app.wakeToolbar() }
                            onMovementEnded: {
                                followLatest=atYEnd || contentY+height>=contentHeight-2
                                alignLatest()
                            }
                            onVisibleChanged: {
                                followLatest=true
                                Qt.callLater(alignLatest)
                            }
                            onContentHeightChanged: Qt.callLater(alignLatest)
                            onHeightChanged: Qt.callLater(alignLatest)
                            Column {
                                id: words
                                width: transcript.width
                                Label {
                                    width:parent.width
                                    visible: app.full && !!panel.view.sent
                                    text:"Sent  "+panel.view.sent
                                    opacity:.68
                                }
                                Label {
                                    width:parent.width
                                    visible: !!panel.view.pending
                                    text:(app.full ? (panel.view.uncertain ? "Check  " : "Pending  ") : "")+panel.view.pending
                                    color: app.full || panel.view.uncertain ? look.warn : look.fg
                                }
                                Label {
                                    width:parent.width
                                    visible: !!panel.view.partial
                                    text:panel.view.partial
                                    font.italic: app.full
                                }
                            }
                        }
                        ActionButton {
                            id: hidePreview
                            quiet: true
                            theme: look
                            anchors.right: parent.right
                            anchors.top: parent.top
                            width: 44
                            height: 44
                            tooltipText: "Hide preview until enabled in Settings"
                            Accessible.role: Accessible.Button
                            Accessible.name: tooltipText
                            Accessible.onPressAction: clicked()
                            Glyph {
                                anchors.centerIn: parent
                                symbol: "close"
                                ink: look.fg
                                scale: 0.7
                            }
                            onClicked: { app.panelTapped(); app.update("preview","off") }
                        }
                    }
                    Label {
                        visible: app.copied || (app.expanded && !app.showWords && !!panel.view.pending)
                        text:app.copied ? "Copied to clipboard" : "Text pending · Preview off"
                    }
                    Label {
                        visible: panel.reviewing && app.showWords && !!(panel.view.pending || panel.view.partial)
                        width: parent.width
                        text: "Copy replaces the clipboard."
                        opacity: 0.75
                        font.pixelSize: look.small
                    }

                }
            }
        }
    }
}
