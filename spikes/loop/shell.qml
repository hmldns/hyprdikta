import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

ShellRoot {
    id: root
    property string phase: "starting"
    property string draft: ""
    property string message: ""
    property bool live: true
    property string mode: ""
    property bool armed: false
    property bool paused: false
    property bool applying: false
    property string delivered: ""
    property int committedLength: 0
    property int anchor: 0
    property string address: ""
    property string destination: ""
    property string inputKind: ""
    property string location: ""
    function forgetTarget() {
        address = ""
        destination = ""
        inputKind = ""
        location = ""
    }
    function locationEvent(event) {
        if (!address || location === "closed") return
        const id = event.data.replace(/^0x/, "")
        if (event.name === "closewindow" && id === address) {
            location = "closed"
            if (mode === "tty") worker.write("closed\n")
            else pauseLive()
        }
        if (event.name === "activewindowv2")
            location = id === address ? "here" : "away"
    }

    function pauseLive() {
        if (!armed || applying || paused) return
        paused = true
        worker.write("pause\n")
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            root.locationEvent(event)
            if (root.mode === "tty") {
                if ((root.recording || root.waiting) && event.name === "activewindowv2")
                    worker.write("check\n")
                return
            }
            if (root.mode !== "pad" && root.mode !== "terminal" &&
                ((event.name === "activewindowv2" && root.location !== "here") ||
                 ["workspacev2", "focusedmon", "configreloaded"].includes(event.name)))
                root.pauseLive()
        }
    }
    // Retry the readiness check only. The bridge owns the committed suffix.
    Timer {
        interval: 300
        repeat: true
        running: root.waiting || (root.recording && root.mode === "tty" && root.away)
        onTriggered: worker.write("check\n")
    }
    function appendPad(addition) {
        const start = pad.cursorPosition
        applying = true
        pad.insert(start, addition)
        pad.cursorPosition = start + addition.length
        anchor = pad.cursorPosition
        delivered += addition
        applying = false
    }
    function updateDraft(e) {
        if (e.state === "commit") committedLength = e.text.length
        if (mode === "terminal" || mode === "tty") delivered = e.delivered
        if (e.paused) paused = true
        const extendsPrefix = e.text.startsWith(delivered)
        if (mode === "pad" && e.state !== "draft" && armed && !paused) {
            if (pad.cursorPosition !== anchor || pad.selectionStart !== pad.selectionEnd || !extendsPrefix)
                pauseLive()
            else if (e.text.length > delivered.length)
                appendPad(e.text.slice(delivered.length))
        }
        if (e.state !== "draft" && !extendsPrefix) pauseLive()
        draft = extendsPrefix ? e.text.slice(delivered.length) : e.text
        if (e.state === "done") {
            armed = false
            paused = false
            phase = !extendsPrefix ? "conflict" : e.waiting ? "waiting" : draft.length ? "review" : "sent"
        }
    }
    property int lang: 0
    readonly property var languages: ["en", "ru", "uk"]
    readonly property bool recording: phase === "recording"
    readonly property bool review: ["review", "changed", "conflict", "uncertain"].includes(phase)
    readonly property bool copyOnly: location === "closed" || phase === "conflict" || phase === "uncertain"
    readonly property bool selected: mode === "pad" && pad.selectionStart !== pad.selectionEnd
    readonly property bool waiting: phase === "waiting"
    readonly property bool away: location !== "here" && location !== "closed"
    readonly property bool terminalLive: mode === "tty" && (recording || waiting || phase === "finishing")
    readonly property bool held: review || paused || waiting || (terminalLive && location !== "here")
    readonly property bool separateStop: recording && mode !== "review" && !paused && location !== "closed"
    readonly property string nextAction: copyOnly ? "Copy text" :
        location !== "here" ? (mode === "tty" ? "Return & insert" : "Go to target") :
        selected ? "Place caret first" : delivered ? "Insert remaining" : "Insert"
    readonly property bool busy: ["starting", "saving", "finishing"].includes(phase)
    readonly property color jade: "#8bcbb1"

    function stopOnly() {
        if (!separateStop) return
        paused = true
        phase = "finishing"
        worker.write("stop-only\n")
    }
    function action() {
        if (busy) return
        if (waiting) {
            worker.write("return\n")
        } else if (recording) {
            phase = "finishing"
            worker.write("stop\n")
        } else if (review) {
            if (copyOnly) {
                Quickshell.clipboardText = draft
                message = "Copied"
            } else if (location !== "here" && mode !== "tty") {
                worker.write("return\n")
            } else if (mode === "pad") {
                if (selected || !pad.activeFocus) return
                appendPad(draft)
                draft = ""
                phase = "sent"
            } else {
                phase = "saving"
                worker.write(location === "here" ? "insert\n" : "return-insert\n")
            }
        } else {
            forgetTarget()
            draft = ""
            delivered = ""
            committedLength = 0
            paused = false
            message = ""
            mode = ""
            anchor = pad.cursorPosition
            armed = live
            phase = "starting"
            const route = !live ? "review" : pad.activeFocus && pad.selectionStart === pad.selectionEnd ? "pad" : "auto"
            worker.write(languages[lang] + " " + route + "\n")
        }
    }
    TargetMarker {
        id: marker
        address: root.recording && root.location !== "closed" ? root.address : ""
        targetPid: 0
        stableId: ""
        held: root.held || root.mode === "review"
        dockLeft: panel.anchors.left
        dockTop: panel.anchors.top
    }
    IpcHandler {
        function markerBounds(): string { return marker.bounds }
        function markerState(): string { return marker.visible ? "microphone" : "hidden" }
        target: "hyprdikta"
        function targetState(): string { return root.location + "/" + root.inputKind }
        function state(): string { return root.phase }
        function queued(): bool { return root.committedLength > root.delivered.length }
        function progress(): string { return root.mode + "-" + root.held + "-" + root.delivered.length }
        function check(): bool { return Quickshell.env("HYPRDIKTA_SAMPLE") === "1" && pad.text.startsWith("And so my fellow") }
        function close(): void { Qt.quit() }
    }
    Process {
        id: worker
        stdinEnabled: true
        command: ["python3", "-u", Quickshell.shellPath("bridge.py")]
        running: true
        stdout: SplitParser {
            onRead: data => {
                const e = JSON.parse(data)
                if (e.state === "bound") {
                    marker.targetPid = e.pid
                    marker.stableId = e.stableId
                    root.address = e.address.replace(/^0x/, "")
                    root.destination = e.app + (e.workspace > 0 ? "  ·  WS " + e.workspace : "")
                    root.inputKind = e.kind + " · " + e.route
                    root.location = "here"
                    return
                }
                if (e.state === "readiness") {
                    if (root.location !== "closed") root.location = e.location
                    if (e.manual) root.paused = true
                    if (e.delivered.startsWith(root.delivered)) {
                        const added = e.delivered.slice(root.delivered.length)
                        if (added && root.draft.startsWith(added)) root.draft = root.draft.slice(added.length)
                        root.delivered = e.delivered
                    }
                    return
                }
                if (e.state === "navigation") {
                    root.location = e.result
                    if (e.result === "here" && root.phase === "changed") root.phase = "review"
                    return
                }
                if (e.state === "idle") root.forgetTarget()
                if (e.state === "draft" || e.state === "commit" || e.state === "done") {
                    if (root.phase === "saving") return
                    root.updateDraft(e)
                    return
                }
                if (e.state === "changed" && root.location === "here") root.location = "away"
                root.phase = e.state
                if (e.state === "recording") {
                    root.mode = e.mode
                    if (e.mode === "review") { root.armed = false; root.paused = false }
                }
                if (["idle", "error", "sent", "review"].includes(e.state)) {
                    root.armed = false
                    root.paused = false
                }
                if (e.state === "review" || (e.state === "uncertain" && e.text)) root.draft = e.text
                if (["idle", "error", "sent"].includes(e.state)) root.draft = ""
                root.message = e.message || ""
            }
        }
        onExited: { root.phase = "failed"; root.message = "Helper closed. Restart the test." }
    }

    FloatingWindow {
        visible: true
        title: "HyprDikta  ·  Scratchpad"
        implicitWidth: 500
        implicitHeight: 380
        color: "#101e19"
        Text {
            x: 24; y: 24
            text: "HyprDikta   /   Scratchpad"
            font.pixelSize: 18
            color: root.jade
        }
        Rectangle {
            anchors { fill: parent; margins: 22; topMargin: 68 }
            color: "#1b3028"; radius: 12
            border.color: pad.activeFocus ? root.jade : "#486256"
            Text {
                anchors { fill: parent; margins: 16 }
                visible: pad.text.length === 0
                text: "Tap Record and pause between sentences. Finished words appear here. Move the cursor or type to pause live insertion."
                color: "#a5bfb2"; font.pixelSize: 17; wrapMode: Text.Wrap
            }
            Flickable {
                id: area
                anchors { fill: parent; margins: 16 }
                clip: true
                contentHeight: Math.max(height, pad.implicitHeight)
                TextEdit {
                    id: pad
                    focus: true
                    width: area.width; height: area.contentHeight
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    font.pixelSize: 17; color: "#dfede5"
                    selectByMouse: true
                    onCursorPositionChanged: if (root.mode === "pad" || root.phase === "starting") root.pauseLive()
                    onSelectionStartChanged: if (root.mode === "pad" || root.phase === "starting") root.pauseLive()
                    onSelectionEndChanged: if (root.mode === "pad" || root.phase === "starting") root.pauseLive()
                    onTextChanged: if (root.mode === "pad" || root.phase === "starting") root.pauseLive()
                    onCursorRectangleChanged: {
                        if (cursorRectangle.y < area.contentY) area.contentY = cursorRectangle.y
                        else if ((cursorRectangle.y + cursorRectangle.height) > area.contentY + area.height)
                            area.contentY = (cursorRectangle.y + cursorRectangle.height) - area.height
                    }
                }
            }
        }
    }
    component Action: Rectangle {
        required property string label
        signal clicked()
        property bool primary: false
        radius: 12
        color: tap.pressed ? "#c1e5d6" : primary ? (root.recording ? "#ffaf98" : root.jade) : "#2a453a"
        opacity: enabled ? 1 : .55
        Text { anchors.centerIn: parent; text: parent.label; color: parent.primary || tap.pressed ? "#10221c" : "#e1eee8"; font.pixelSize: 16; font.weight: Font.DemiBold }
        TapHandler { id: tap; onTapped: parent.clicked() }
    }
    PanelWindow {
        id: panel
        implicitWidth: Math.min(364, screen.width - 24)
        implicitHeight: 318
        readonly property string dock: Quickshell.env("HYPRDIKTA_DOCK") || "bottom-left"
        anchors {
            top: panel.dock.startsWith("top")
            bottom: !panel.dock.startsWith("top")
            right: panel.dock.endsWith("right")
            left: !panel.dock.endsWith("right")
        }
        margins { left: 12; right: 12; top: 12; bottom: 12 }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.namespace: "hyprdikta-loop"
        Rectangle {
            anchors.fill: parent
            radius: 20
            color: "#f2142620"
            border.color: "#719c87"
            Rectangle {
                x: 18; y: 26; width: 10; height: 10; radius: 5
                color: root.recording ? "#ff926e" : root.held ? "#ffd37e" : root.jade
            }
            Text {
                x: 38; y: 19; width: parent.width - 164
                font.pixelSize: 16; font.weight: Font.DemiBold; color: "#dfede5"
                elide: Text.ElideRight
                text: "HyprDikta · " + (root.waiting ? "Waiting" : root.paused ? "Holding" : root.review ?
                          (root.message === "Copied" ? "Copied" : root.copyOnly ? "Check text" : "Pending") : root.recording ? (root.mode === "review" ? "Preview" : root.mode === "tty" ? "Terminal" : "Live") : root.busy ? "Working" : "Local")
            }
            Action {
                x: parent.width - 118; y: 10; width: 54; height: 42
                label: root.languages[root.lang].toUpperCase()
                enabled: !root.busy && !root.review && !root.recording && !root.waiting
                onClicked: root.lang = (root.lang + 1) % 3
            }
            Action { x: parent.width - 56; y: 10; width: 44; height: 42; label: "×"; onClicked: Qt.quit() }
            Action {
                x: 14; y: 58; height: 42; width: 150
                label: root.live ? "Live  ✓" : "Review first"
                enabled: !root.busy && !root.review && !root.recording && !root.waiting
                onClicked: root.live = !root.live
            }
            Action {
                x: 174; y: 58; height: 42; width: parent.width - 188
                label: "Test terminal"
                enabled: !root.busy && !root.review && !root.recording && !root.waiting
                onClicked: { root.phase = "starting"; worker.write("terminal\n") }
            }
            Rectangle {
                id: destinationRow
                visible: root.address !== ""
                x: 14; y: 106; width: parent.width - 28; height: 50
                radius: 11; color: root.held ? "#533f24" : "#263f36"
                Column {
                    x: 12; width: parent.width - back.width - 25
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    Text {
                        width: parent.width; elide: Text.ElideMiddle
                        textFormat: Text.PlainText
                        text: root.destination
                        color: "#dfede5"; font.pixelSize: 14; font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width; elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: root.terminalLive && !root.paused && root.location !== "closed" ?
                              (root.location === "here" ? "● Ready · Terminal" : "Waiting · Return to insert") :
                              (root.paused ? "Held · Stop to review" : root.inputKind) + (root.location === "here" ? " · Focused" :
                              root.location === "closed" ? " · Closed" :
                              root.location === "unavailable" ? " · Unavailable" : " · Away")
                        color: root.location === "here" && !root.held ? root.jade : "#ffd37e"
                        font.pixelSize: 13
                    }
                }
                Action {
                    id: back
                    anchors.right: parent.right
                    anchors.rightMargin: 3
                    anchors.verticalCenter: parent.verticalCenter
                    width: 86; height: 44
                    primary: true
                    label: root.location === "closed" ? "Closed" : "↗  Go to"
                    enabled: !root.busy && root.location !== "closed" && root.location !== "here" && root.phase !== "failed"
                    onClicked: worker.write("return\n")
                }
            }
            Flickable {
                id: view
                x: 18; y: destinationRow.visible ? 166 : 110; width: parent.width - 36; height: destinationRow.visible ? 82 : 138
                clip: true
                contentHeight: preview.implicitHeight
                onContentHeightChanged: contentY = Math.max(0, contentHeight - height)
                Text {
                    id: preview
                    width: view.width
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: "#dfede5"; font.pixelSize: 16
                    text: root.waiting ? "Will insert when the terminal is focused. " + root.draft :
                          root.review ? ((root.phase === "conflict" ? "Transcript changed. Check inserted words. " :
                          root.phase === "uncertain" ? "Check the field before copying. " : "") + root.draft) :
                          root.paused ? (root.draft || "Listening. Stop to review held words.") :
                          root.message || root.draft || (
                          root.recording ? (root.delivered ? "Inserted. Listening…" : "Listening…") :
                          root.phase === "sent" ? (root.mode === "pad" ? "Inserted in the scratchpad." : "Text sent. Check the field.") : "Focus a text field to try local dictation.")
                }
            }
            Action {
                x: 14; y: parent.height - 64; height: 50; width: root.separateStop || root.waiting ? parent.width - 211 : parent.width - 144
                primary: true
                enabled: !root.busy && root.phase !== "failed" && !(root.review && root.selected && root.location === "here" && !root.copyOnly)
                label: root.waiting ? "Return & insert" : root.separateStop ? "Stop & insert" : root.recording ? "Stop" : root.review ? root.nextAction : root.busy ? "…" : "Record"
                onClicked: root.action()
            }
            Action {
                visible: root.separateStop || root.waiting
                x: parent.width - 189; y: parent.height - 64; width: 96; height: 50
                label: root.waiting ? "Review" : "Stop only"
                onClicked: {
                    if (root.waiting) worker.write("review\n")
                    else root.stopOnly()
                }
            }
            Action {
                width: root.separateStop || root.waiting ? 72 : 106
                x: parent.width - width - 14; y: parent.height - 64; height: 50
                label: root.recording ? "Cancel" : root.review || root.waiting ? "Discard" : "Clear"
                enabled: !root.busy && root.phase !== "failed"
                onClicked: { root.armed = false; root.phase = "saving"; worker.write("clear\n") }
            }
        }
    }
}
