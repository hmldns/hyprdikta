import QtQuick
import Quickshell

// Lives on the non-focusable widget layer. Navigation never starts dictation.
Item {
    id: root
    required property var theme
    required property string destination
    required property string appName
    required property int days
    required property bool idle
    signal request(var payload)
    signal back()
    implicitHeight: header.implicitHeight+footer.implicitHeight+2*theme.gap+
        Math.max(theme.body*7, selected ? words.implicitHeight : entries.contentHeight)
    property var rows: []
    property var selected: null
    property int page: 0
    property bool more: false
    property double token: 0
    property string message: ""
    property bool warning: false
    property bool waiting: false
    property bool confirmDelete: false
    readonly property bool canInsert: idle && !!destination && !!token && !waiting
    readonly property var names: ({inserted:"Inserted", submitted:"Submitted", cancelled:"Cancelled",
        pending:"Pending", partial:"Partial", failed:"Failed", interrupted:"Interrupted"})
    function ink(status) {
        if (status==="inserted" || status==="submitted") return theme.success
        if (status==="failed") return theme.error
        return status==="cancelled" ? theme.fg : theme.warn
    }
    function stamp(entry) {
        const date=new Date(entry.time*1000)
        const today=date.toDateString()===new Date().toDateString()
        return Qt.formatDateTime(date,today ? "hh:mm" : "MMM d hh:mm")
    }
    function clear() {
        rows=[]; selected=null; token=0; waiting=false; confirmDelete=false
        message=""; warning=false; more=false
    }
    function ask(data) {
        if (waiting || !visible) return
        waiting=true; confirmDelete=false; message=""; warning=false
        request(data)
    }
    function list(index) {
        page=index
        ask({op:"list",page:index})
    }
    function insert(id) {
        if (!canInsert) return
        ask({op:"insert",entry:id,token:token,destination:destination})
        token=0
    }
    function receive(result) {
        if (!visible || !waiting) return
        waiting=false
        if (result.error) {
            message=result.error; warning=true; token=0
        } else if (result.inserted) {
            message="Inserted once. No Enter sent."
        } else if (result.deleted) {
            list(page)
        } else if (result.item) {
            selected=result.item; token=result.token
            detail.contentY=0
        } else if (result.items) {
            if (!result.items.length && page>0) {list(page-1); return}
            selected=null; rows=result.items; token=result.token; more=result.more
            entries.positionViewAtBeginning()
        }
    }
    onVisibleChanged: {clear(); if (visible) list(0)}
    Timer {
        running: root.visible
        repeat: true
        interval: 1000
        onTriggered: {
            if (!root.waiting && root.rows.some(row=>row.expires*1000<=Date.now())) {
                root.clear()
                root.list(0)
            }
        }
    }
    component Caption: Text {
        font.family: root.theme.family
        font.pixelSize: root.theme.small
        color: root.theme.fg
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }
    component Button: ActionButton {
        theme: root.theme
        enabled: !root.waiting
        Accessible.name: text
    }
    Column {
        id: header
        width: parent.width
        spacing: root.theme.gap
        Row {
            width: parent.width
            spacing: root.theme.gap
            Button {
                id: backButton
                text: root.selected ? "List" : "Back"
                onClicked: root.selected ? root.list(root.page) : root.back()
            }
            Caption {
                anchors.verticalCenter: parent.verticalCenter
                font.bold: true
                font.pixelSize: root.theme.body
                width: parent.width-backButton.width-parent.spacing
                text: root.selected ? root.names[root.selected.verdict]+" · "+root.stamp(root.selected) : "History · "+root.days+(root.days===1 ? " day" : " days")
                color: root.selected ? root.ink(root.selected.verdict) : root.theme.accent
            }
        }
        Caption {
            width: parent.width
            text: !root.idle ? "Browse and copy earlier dictations. Finish the current run to insert again."
                : root.selected ? "Copy replaces the clipboard. Insert again types the full text without Enter."
                : "Tap text to preview or copy. The arrow inserts the full text without Enter."
        }
        Caption {
            width: parent.width
            elide: Text.ElideMiddle
            maximumLineCount: 1
            wrapMode: Text.NoWrap
            color:root.theme.accent
            visible: root.idle
            text: root.destination ? "Insert again → "+root.appName : "Focus a window to insert"
        }
        Caption {
            width: parent.width
            visible: !!root.selected && (root.selected.sent>0 || ["interrupted","failed"].includes(root.selected.verdict))
            color: root.theme.warn
            text: "Check for words already inserted."
        }
        Caption {
            width: parent.width
            visible: !!root.message || root.waiting
            text: root.waiting ? "Working…" : root.message
            color: root.warning ? root.theme.error : root.theme.success
        }
    }
    ListView {
        id: entries
        visible: !root.selected
        anchors { top:header.bottom; bottom:footer.top; left:parent.left; right:parent.right; margins:0; topMargin:root.theme.gap; bottomMargin:root.theme.gap }
        clip:true
        boundsBehavior: Flickable.StopAtBounds
        model: root.rows
        Caption {
            anchors.centerIn: parent
            visible: !root.waiting && !root.rows.length && !root.message
            text: root.idle ? "No saved dictations" : "No earlier dictations"
        }
        delegate: Item {
            id: row
            required property var modelData
            width: entries.width
            height: Math.max(56,root.theme.body*4.5)
            Button {
                anchors { left:parent.left; right:again.left; top:parent.top; bottom:parent.bottom }
                quiet:true
                Accessible.name: root.names[row.modelData.verdict]+" · "+root.stamp(row.modelData)
                onClicked: root.ask({op:"open",entry:row.modelData.id})
                Glyph {
                    id: statusIcon
                    anchors.verticalCenter: parent.verticalCenter
                    symbol: row.modelData.verdict
                    ink: root.ink(symbol)
                }
                Column {
                    anchors { left:statusIcon.right; right:parent.right; verticalCenter:parent.verticalCenter; margins:root.theme.gap }
                    Caption {
                        width: parent.width
                        text: root.stamp(row.modelData)+" · "+root.names[row.modelData.verdict]
                        color: statusIcon.ink
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                    Caption {
                        width:parent.width
                        text:row.modelData.text
                        font.pixelSize: root.theme.body
                        maximumLineCount: 1
                        elide: Text.ElideRight
                    }
                }
            }
            Button {
                id: again
                anchors.right:parent.right
                anchors.verticalCenter:parent.verticalCenter
                width:44
                height:44
                quiet:true
                enabled: root.canInsert
                tooltipText: "Insert again without Enter"
                Accessible.name: tooltipText
                Glyph {anchors.centerIn:parent; symbol:"again"; ink:root.theme.accent}
                onClicked: root.insert(row.modelData.id)
            }
            Rectangle { anchors.bottom:parent.bottom; width:parent.width; height:1; color:root.theme.fg; opacity:0.14 }
        }
    }
    Flickable {
        id: detail
        visible: !!root.selected
        anchors { top:header.bottom; bottom:footer.top; left:parent.left; right:parent.right; topMargin:root.theme.gap; bottomMargin:root.theme.gap }
        contentHeight: words.implicitHeight
        clip:true
        boundsBehavior:Flickable.StopAtBounds
        Caption {
            id: words
            width:detail.width
            text:root.selected?.text ?? ""
            font.pixelSize:root.theme.body
        }
    }
    Flow {
        id: footer
        anchors.bottom:parent.bottom
        width:parent.width
        spacing:root.theme.gap
        Button {visible:!root.selected && root.page>0; text:"Newer"; onClicked: root.list(root.page-1)}
        Button {visible:!root.selected && root.more; text:"Older"; onClicked: root.list(root.page+1)}
        Button {visible:!root.selected && !root.token; text:"Refresh"; onClicked: root.list(root.page)}
        Button {
            visible: !!root.selected
            text:"Copy"
            onClicked:{
                Quickshell.clipboardText=root.selected.text
                root.confirmDelete=false
                root.message="Copied to clipboard"
                root.warning=false
            }
        }
        Button {
            visible: !!root.selected
            text:"Insert again"
            enabled:root.canInsert
            primary:true
            onClicked: root.insert(root.selected.id)
        }
        Button {
            visible: !!root.selected
            text:root.confirmDelete ? "Confirm delete" : "Delete"
            onClicked: {
                if (root.confirmDelete) root.ask({op:"delete",entry:root.selected.id})
                else root.confirmDelete=true
            }
        }
    }
}
