import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

ShellRoot {
    id: app
    Look { id: look }
    property var snapshot: null
    property var prefs: ({language:"en", immediate:true, live:true, keepOpen:false, preview:"pending", dock:"bottom-left", swipe:true})
    property int serial: 0
    readonly property var candidate: Hyprland.activeToplevel?.lastIpcObject
    readonly property string candidateName: candidate?.class || "Focus a window"
    property bool shown: false
    property bool expanded: false
    property bool revealed: false
    property bool copied: false
    property string problem: ""
    readonly property var session: snapshot?.session ?? ({id:0, phase:"idle", partial:"", pending:"", sent:"", error:""})
    readonly property var target: snapshot?.target ?? null
    readonly property string phase: session.phase
    readonly property string location: snapshot?.location ?? "unavailable"
    readonly property bool ready: socket.connected && snapshot !== null
    readonly property bool recording: phase === "recording"
    readonly property bool idle: phase === "sent" || phase === "idle"
    readonly property bool busy: phase === "starting" || phase === "finishing"
    readonly property bool closed: location === "closed" || location === "blocked"
    readonly property bool away: location !== "here"
    readonly property bool held: !session.armed || away
    readonly property string issue: problem || session.error || snapshot?.notice || ""
    readonly property bool showWords: prefs.preview !== "off" || revealed
    readonly property bool full: expanded || prefs.preview === "full"
    readonly property string status: {
        if (!ready) return "Connecting…"
        if (phase === "error") return "Check dictation"
        if (phase === "sent") return "Sent"
        if (phase === "waiting") return "Waiting for terminal"
        if (phase === "review") return "Ready to review"
        if (phase === "starting") return "Starting microphone…"
        if (phase === "finishing") return "Finishing…"
        if (recording) return "Recording · " + (session.armed ? (away ? "Waiting" : "Live") : "Review")
        return "Ready"
    }

    function send(action, settings) {
        if (!ready) return
        const msg = {version:1, id:session.id, request:++serial, action:action}
        if (settings) msg.settings=settings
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
        revealed=false
        copied=false
        problem=""
    }
    function start() {
        if (!ready || !idle || settingsWindow.visible) return
        clearView()
        // The service binds the foreground destination before showing this panel.
        send("start")
    }
    function activate() {
        if (settingsWindow.visible) return
        if (!ready) { shown=true; problem="Service unavailable. Check HyprDikta status."; return }
        if (recording) send("stop")
        else if (idle && prefs.immediate) start()
        else shown=true
    }
    function dismiss() {
        clearView()
        if (ready) send("cancel")
        shown=false
    }
    function receive(line) {
        const next=JSON.parse(line)
        if (next.version!==1 || (snapshot && next.sequence<=snapshot.sequence)) return
        const prev=phase
        snapshot=next
        if (next.request>=serial) prefs=next.settings
        if (prev!==phase) {
            if (phase==="sent") {
                clearView()
                shown=prefs.keepOpen
                if (!shown) send("cancel")
            } else if (!idle) shown=true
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
            if (event.name === "configreloaded" && Quickshell.env("HYPRDIKTA_BIND") === "1") bindKey.running=true
            if (app.target && !app.idle && ["activewindowv2","closewindow","workspacev2"].includes(event.name))
                check.restart()
        }
    }
    Timer { id: check; interval: 50; onTriggered: app.send("check") }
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
        function settings(): void { settingsWindow.visible=true }
        function status(): string { return app.ready ? app.phase : "offline" }
        function metrics(): string {
            return JSON.stringify({phase:app.phase, shown:app.shown, settings:settingsWindow.visible,
                location:app.location, marker:marker.bounds, sent:app.session.sent.length,
                queued:app.session.pending.length, partial:app.session.partial.length,
                language:app.prefs.language, dock:app.prefs.dock, expanded:app.expanded, preview:transcript.visible, panelWidth:panel.width})
        }
        function stop(): void { app.send("stop") }
        function hold(): void { app.send(app.phase==="waiting" ? "review" : "stop-only") }
        function cancel(): void { app.dismiss() }
    }

    Preferences {
        id: settingsWindow
        theme: look
        settings: app.prefs
        notice: app.snapshot?.notice || ""
        onChange: (key,value)=>app.update(key,value)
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
    component Key: ActionButton { theme: look }
    PanelWindow {
        id: panel
        visible: app.shown
        implicitWidth: Math.min(screen.width-2*look.margin, app.expanded ? look.wide : look.narrow)
        implicitHeight: Math.min(screen.height-48, content.implicitHeight+2*look.pad+card.borderTop+card.borderBottom)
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
        Surface {
            id: card
            anchors.fill: parent
            Flickable {
                id: page
                anchors.fill: parent
                anchors.leftMargin: look.pad+card.borderLeft
                anchors.rightMargin: look.pad+card.borderRight
                anchors.topMargin: look.pad+card.borderTop
                anchors.bottomMargin: look.pad+card.borderBottom
                contentHeight: content.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip:true
                Column {
                    id: content
                    width: page.width
                    spacing: look.gap
                    Row {
                        width: parent.width
                        spacing: look.gap
                        Column {
                            width: parent.width-controls.width-look.gap
                            anchors.verticalCenter: parent.verticalCenter
                            Label {
                                text:"HyprDikta  /  "+app.prefs.language.toUpperCase()
                                font.pixelSize: look.title
                                font.bold:true
                            }
                            Label {
                                text: app.status
                                width: parent.width
                                color: app.issue ? look.error : app.held && !app.idle ? look.warn : look.accent
                                font.pixelSize: look.small
                            }
                        }
                        Row {
                            id: controls
                            spacing:look.gap
                            Key { text: app.expanded ? "Less" : "More"; onClicked: app.expanded=!app.expanded }
                            Key { text: "⚙"; onClicked: settingsWindow.visible=true }
                        }
                    }
                    Label {
                        visible: app.phase === "idle" && !app.issue
                        width: parent.width
                        elide: Text.ElideMiddle
                        wrapMode: Text.NoWrap
                        maximumLineCount: 1
                        text: settingsWindow.visible ? "Close Settings to record" : "Target · " + app.candidateName
                    }
                    Row {
                        visible: !!app.target
                        width: parent.width
                        spacing: look.gap
                        Label {
                            width: parent.width-(back.visible ? back.width+look.gap : 0)
                            anchors.verticalCenter: parent.verticalCenter
                            text: (app.target?.app || "Window")+" · WS "+(app.target?.workspace || "–")+" · "+
                                (app.closed ? "Unavailable" : app.away ? "Away" : "Focused")
                            elide: Text.ElideMiddle
                            maximumLineCount:1
                            wrapMode:Text.NoWrap
                        }
                        Key {
                            id: back
                            visible: app.away && !app.closed && !app.idle
                            text:"Go to"
                            onClicked: app.send("go-to")
                        }
                    }
                    Label {
                        visible: !!app.issue
                        width: parent.width
                        color: look.error
                        text: app.expanded ? app.issue : app.issue.split(".")[0]+"."
                    }
                    Label {
                        visible: app.recording && !app.session.partial && !app.session.pending && !app.full && app.showWords
                        text: app.session.sent ? "Sent · Listening…" : "Listening…"
                        color: look.accent
                    }
                    Flickable {
                        id: transcript
                        visible: app.showWords && !!(app.session.pending || app.session.partial || (app.full && app.session.sent))
                        width: parent.width
                        height: Math.min(words.implicitHeight, app.expanded ? Math.round(panel.screen.height*0.32) : Math.ceil(look.body*3.2))
                        clip:true
                        contentHeight: words.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds
                        onContentHeightChanged: contentY=Math.max(0,contentHeight-height)
                        onHeightChanged: contentY=Math.max(0,contentHeight-height)
                        Column {
                            id: words
                            width: transcript.width
                            Label {
                                width:parent.width
                                visible: app.full && !!app.session.sent
                                text:"Sent  "+app.session.sent
                                opacity:.68
                            }
                            Label {
                                width:parent.width
                                visible: !!app.session.pending
                                text:(app.session.uncertain ? "Check  " : "Pending  ")+app.session.pending
                                color:look.warn
                            }
                            Label {
                                width:parent.width
                                visible: !!app.session.partial
                                text:app.session.partial
                                font.italic:true
                            }
                        }
                    }
                    Label {
                        visible: app.copied || (!app.showWords && (app.phase==="waiting" || app.phase==="review"))
                        text:app.copied ? "Copied to clipboard" : "Text pending · Preview off"
                    }
                    Label {
                        visible: (app.phase==="error" || app.phase==="review") && app.showWords && !!(app.session.pending || app.session.partial)
                        width: parent.width
                        text: "Copy replaces the clipboard."
                        opacity: 0.75
                        font.pixelSize: look.small
                    }
                    Flow {
                        width: parent.width
                        spacing: look.gap
                        Key {
                            visible: app.idle
                            primary:true
                            enabled: app.ready && !settingsWindow.visible
                            text: "Record"
                            onClicked: app.start()
                        }
                        Key {
                            visible: app.recording
                            text: app.session.armed ? "Stop & insert" : "Stop"
                            primary:true
                            onClicked: app.send("stop")
                        }
                        Key {
                            visible: app.recording && app.session.armed
                            text:"Stop only"
                            onClicked: app.send("stop-only")
                        }
                        Key {
                            visible: app.phase==="waiting"
                            text:"Review"
                            onClicked: app.send("review")
                        }
                        Key {
                            visible: app.phase==="review"
                            enabled: !app.away && app.showWords
                            primary:true
                            text: app.session.sent ? "Insert remaining" : "Insert"
                            onClicked: app.send("insert")
                        }
                        Key {
                            visible: !app.showWords && !app.idle
                            text:"Reveal"
                            onClicked: app.revealed=true
                        }
                        Key {
                            visible: (app.phase==="error" || app.phase==="review") && app.showWords && !!(app.session.pending || app.session.partial)
                            text:"Copy"
                            onClicked: {
                                Quickshell.clipboardText=app.session.pending+app.session.partial
                                app.copied=true
                            }
                        }
                        Key {
                            text: app.idle ? "Close" : app.recording || app.busy ? "Cancel" : "Discard"
                            onClicked: app.dismiss()
                        }
                    }
                }
            }
        }
    }
}
