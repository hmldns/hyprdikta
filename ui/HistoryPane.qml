import QtQuick
import QtQuick.Shapes
import QtQuick.Controls as C
import Quickshell

// One scroll position for previews and full entries. The service owns the text.
Item {
    id: root
    required property var theme
    required property string destination
    required property string appName
    required property bool idle
    signal request(var payload)
    signal close()
    readonly property int rowHeight: 44 + Math.ceil(theme.body*1.4) + theme.gap
    implicitHeight: header.implicitHeight + theme.gap + rowHeight*Math.min(6,Math.max(3,rows.count))
    ListModel { id: rows }
    property var selected: null
    property var pending: null
    property double serial: 0
    property bool more: false
    property double copied: 0
    property double confirmDelete: 0
    property string error: ""
    readonly property bool canInsert: idle && !!destination && !pending
    readonly property var names: ({inserted:"Inserted", submitted:"Submitted", cancelled:"Cancelled",
        pending:"Pending", partial:"Partial", failed:"Failed", interrupted:"Interrupted"})
    function ink(status) {
        if (status==="inserted" || status==="submitted") return theme.success
        if (status==="failed") return theme.error
        return status==="cancelled" ? theme.fg : theme.warn
    }
    function stamp(seconds) {
        const date=new Date(seconds*1000)
        return Qt.formatDateTime(date,date.toDateString()===new Date().toDateString() ? "hh:mm" : "MMM d hh:mm")
    }
    function reset() {
        pending=null
        selected=null
        more=false
        copied=0
        confirmDelete=0
        error=""
        rows.clear()
        if (visible) ask({op:"list"})
    }
    function ask(data, intent, index) {
        if (pending || !visible) return
        confirmDelete=0
        error=""
        pending={intent:intent, index:index, id:data.entry, target:destination}
        request(data)
    }
    function recordingFinished() {
        if (!selected && !pending && entries.atYBeginning) reset()
    }
    function loadOlder() {
        if (!more || pending || !visible || error || !rows.count) return
        // ListView can still report its previous height immediately after append.
        if (entries.atYBeginning && rows.count*rowHeight>entries.height) return
        if (entries.atYEnd || entries.contentY-entries.originY + entries.height + rowHeight >= entries.contentHeight)
            ask({op:"list",before:rows.get(rows.count-1).keyId})
    }
    function remove(index) {
        const id=rows.get(index).keyId
        if (selected?.id===id) selected=null
        rows.remove(index)
    }
    function receive(result, requestId) {
        if (!visible || !pending || requestId!==serial) return
        const action=pending
        pending=null
        if (result.error) {
            error=result.error
        } else if (result.items) {
            for (const item of result.items)
                rows.append({keyId:item.id, time:item.time, verdict:item.verdict,
                    snippet:item.text, expires:item.expires, delivery:""})
            more=result.more
        } else if (result.inserted) {
            rows.setProperty(action.index,"delivery","sent")
        } else if (result.deleted) {
            remove(action.index)
        } else if (result.item && result.item.id===action.id) {
            if (action.intent==="copy") {
                Quickshell.clipboardText=result.item.text
                copied=action.id
                feedback.restart()
            } else if (action.intent==="insert") {
                // Fetch the one-use grant on demand, even for older pages.
                // Never redirect the click to a newly focused application.
                if (!canInsert || destination!==action.target) {
                    error="Destination changed. Nothing inserted."
                    return
                }
                rows.setProperty(action.index,"delivery","blocked")
                ask({op:"insert",entry:action.id,token:result.token,destination:action.target},"send",action.index)
            } else {
                selected=result.item
                rows.setProperty(action.index,"delivery","")
                Qt.callLater(reveal,action.index)
            }
        }
        Qt.callLater(loadOlder)
    }
    function reveal(index) {
        if (!visible || !selected || index>=rows.count || rows.get(index).keyId!==selected.id) return
        entries.forceLayout()
        const item=entries.itemAtIndex(index)
        if (item && item.y+item.height>entries.contentY+entries.height)
            entries.positionViewAtIndex(index, ListView.Beginning)
    }
    onVisibleChanged: reset()
    Timer {
        id: feedback
        interval: 1600
        onTriggered: root.copied=0
    }
    Timer {
        id: confirmation
        interval: 4000
        onTriggered: root.confirmDelete=0
    }
    Timer {
        running: root.visible
        repeat: true
        interval: 1000
        onTriggered: {
            if (root.pending) return
            const now=Date.now()
            for (let i=rows.count-1;i>=0;--i)
                if (rows.get(i).expires*1000<=now) root.remove(i)
        }
    }
    component Caption: Text {
        font.family: root.theme.family
        font.pixelSize: root.theme.small
        color: root.theme.fg
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }
    component IconButton: ActionButton {
        id: button
        required property string symbol
        property color ink: root.theme.fg
        // Small secondary glyphs, with full tablet hit areas.
        quiet: true
        width: 44
        height: 44
        theme: root.theme
        Accessible.name: tooltipText
        Glyph {
            anchors.centerIn: parent
            symbol: button.symbol
            ink: button.ink
            preferredRendererType: Shape.CurveRenderer
            scale: button.symbol==="close" ? 1 : Math.min(1,(root.theme.body+2)/24)
        }
    }
    Column {
        id: header
        width: parent.width
        Item {
            width: parent.width
            height: 44
            Caption {
                id: title
                anchors.verticalCenter: parent.verticalCenter
                text: "History"
                font.bold: true
                font.pixelSize: root.theme.body
                color: root.theme.accent
            }
            Caption {
                anchors { left:title.right; leftMargin:root.theme.gap; right:dismiss.left; verticalCenter:parent.verticalCenter }
                text: root.idle && root.destination ? "→ "+root.appName : ""
                maximumLineCount: 1
                elide: Text.ElideMiddle
                wrapMode: Text.NoWrap
            }
            IconButton {
                id: dismiss
                anchors.right: parent.right
                symbol: "close"
                tooltipText: "Close history"
                onClicked: root.close()
            }
        }
        Caption {
            width: parent.width
            visible: !!root.error
            text: root.error
            color: root.theme.error
        }
    }
    ListView {
        id: entries
        anchors { top:header.bottom; topMargin:root.theme.gap; bottom:parent.bottom; left:parent.left; right:parent.right }
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: rows
        C.ScrollBar.vertical: C.ScrollBar { policy: C.ScrollBar.AsNeeded }
        onContentYChanged: Qt.callLater(root.loadOlder)
        onContentHeightChanged: Qt.callLater(root.loadOlder)
        onMovementStarted: root.confirmDelete=0
        Caption {
            anchors.centerIn: parent
            visible: !root.pending && !rows.count && !root.error
            text: root.idle ? "No saved dictations" : "No earlier dictations"
        }
        delegate: Item {
            id: row
            required property int index
            required property double keyId
            required property double time
            required property string verdict
            required property string snippet
            required property string delivery
            readonly property bool expanded: root.selected?.id===keyId
            readonly property bool confirming: root.confirmDelete===keyId
            width: entries.width-root.theme.gap
            height: Math.max(root.rowHeight, words.y+words.implicitHeight+root.theme.gap)
            function toggle() {
                if (root.pending) return
                root.confirmDelete=0
                if (expanded) root.selected=null
                else root.ask({op:"open",entry:keyId},"expand",index)
            }
            Rectangle {
                anchors.fill: parent
                visible: row.expanded
                color: root.theme.accent
                opacity: 0.09
            }
            Item {
                id: summary
                anchors { left:parent.left; right:actions.left; rightMargin:root.theme.gap }
                height: actions.height
                Glyph {
                    id: statusIcon
                    x: -4
                    scale: Math.min(1,(root.theme.body+2)/24)
                    preferredRendererType: Shape.CurveRenderer
                    anchors.verticalCenter: parent.verticalCenter
                    symbol: row.verdict
                    ink: root.ink(symbol)
                }
                Caption {
                    anchors { left:statusIcon.right; leftMargin:2; right:parent.right; verticalCenter:parent.verticalCenter }
                    text: row.confirming ? "Delete this entry?" : root.stamp(row.time)+" · "+root.names[row.verdict]
                    color: row.confirming ? root.theme.error : statusIcon.ink
                    elide: Text.ElideRight
                    maximumLineCount: 2
                }
                TapHandler { onTapped: row.toggle() }
            }
            Row {
                id: actions
                anchors.right: parent.right
                IconButton {
                    id: copyButton
                    symbol: root.copied===row.keyId ? "insert" : "copy"
                    ink: root.copied===row.keyId ? root.theme.success : root.theme.fg
                    tooltipText: "Copy full text"
                    enabled: !root.pending
                    onClicked: root.ask({op:"open",entry:row.keyId},"copy",row.index)
                }
                ActionButton {
                    id: insertButton
                    quiet: true
                    theme: root.theme
                    height: 44
                    width: Math.max(44, Math.ceil(insertLabel.implicitWidth)+root.theme.gap)
                    tooltipText: row.delivery==="sent" ? "Already inserted" : "Insert full text without Enter"
                    Accessible.name: tooltipText
                    Caption {
                        id: insertLabel
                        anchors.centerIn: parent
                        text: row.delivery==="sent" ? "Sent" : "Insert"
                        color: row.delivery==="sent" ? root.theme.success : root.theme.accent
                    }
                    enabled: root.canInsert && !row.delivery
                    onClicked: root.ask({op:"open",entry:row.keyId},"insert",row.index)
                }
                IconButton {
                    id: deleteButton
                    symbol: row.confirming ? "insert" : "trash"
                    ink: row.confirming ? root.theme.error : root.theme.fg
                    tooltipText: row.confirming ? "Confirm delete" : "Delete"
                    enabled: !root.pending
                    onClicked: {
                        if (row.confirming) root.ask({op:"delete",entry:row.keyId},"delete",row.index)
                        else {
                            root.confirmDelete=row.keyId
                            confirmation.restart()
                        }
                    }
                }
            }
            Caption {
                id: words
                anchors { left:parent.left; right:parent.right; top:summary.bottom }
                text: row.expanded ? root.selected?.text ?? "" : row.snippet
                font.pixelSize: root.theme.body
                maximumLineCount: row.expanded ? 2147483647 : 2
                elide: row.expanded ? Text.ElideNone : Text.ElideRight
                Accessible.role: Accessible.Button
                Accessible.name: row.expanded ? "Collapse dictation" : "Expand dictation"
                Accessible.onPressAction: row.toggle()
                TapHandler { onTapped: row.toggle() }
            }
            Rectangle { anchors.bottom:parent.bottom; width:parent.width; height:1; color:root.theme.fg; opacity:0.14 }
        }
    }
}
