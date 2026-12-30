import QtQuick
import QtQuick.Controls as C
import Quickshell

FloatingWindow {
    id: window
    required property var theme
    required property var settings
    required property var languages
    required property string notice
    signal change(string key, var value)
    visible: false
    title: "hyprdikta · Settings"
    implicitWidth: Math.min(theme.form, screen.width - 2 * theme.margin)
    implicitHeight: Math.min(theme.formHeight, screen.height - 64)
    color: theme.bg
    Surface {
        anchors.fill: parent
        translucent: false
        focus: true
        Keys.onEscapePressed: window.visible = false
        Flickable {
            id: scroll
            anchors.fill: parent
            anchors.margins: window.theme.panelPad
            clip: true
            contentHeight: form.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            C.ScrollBar.vertical: C.ScrollBar {}
            Column {
                id: form
                width: scroll.width - window.theme.gap
                spacing: window.theme.gap
                Row {
                    width: parent.width
                    Text {
                        text: "hyprdikta"
                        color: window.theme.fg
                        font.family: window.theme.family
                        font.pixelSize: window.theme.title
                        font.bold: true
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - done.width
                    }
                    ActionButton {
                        id: done
                        theme: window.theme
                        text: "Done"
                        focusable: true
                        primary: true
                        onClicked: window.visible = false
                    }
                }
                Text {
                    text: window.notice || "Audio uses your system microphone. Changes to language and delivery apply to the next recording."
                    width: parent.width
                    wrapMode: Text.Wrap
                    color: window.notice ? window.theme.error : window.theme.fg
                    font.family: window.theme.family
                    font.pixelSize: window.theme.small
                }
                CheckRow {
                    width: parent.width
                    label: "Record on activation"
                    checked: window.settings.immediate
                    onClicked: window.change("immediate", !window.settings.immediate)
                }
                Choice {
                    theme: window.theme
                    width: parent.width
                    label: "Terminal insertion"
                    options: [
                        {value:"live", label:"Live"},
                        {value:"on-stop", label:"On Stop"},
                        {value:"review", label:"Review first"}
                    ]
                    value: window.settings.insertion
                    onChanged: value => window.change("insertion", value)
                }
                CheckRow {
                    width: parent.width
                    label: "Keep open after delivery"
                    checked: window.settings.keepOpen
                    onClicked: window.change("keepOpen", !window.settings.keepOpen)
                }
                CheckRow {
                    width: parent.width
                    label: "Speech under waveform"
                    checked: window.settings.speechIndicator
                    onClicked: window.change("speechIndicator", !window.settings.speechIndicator)
                }
                Choice {
                    theme: window.theme
                    width: parent.width
                    label: "Transcript preview"
                    options: [{value:"pending", label:"Pending only"}, {value:"full", label:"Full transcript"}, {value:"off", label:"Off"}]
                    value: window.settings.preview
                    onChanged: value => window.change("preview",value)
                }
                CheckRow {
                    width: parent.width
                    label: "Fade toolbar when idle"
                    checked: window.settings.fadeIdle
                    onClicked: window.change("fadeIdle", !window.settings.fadeIdle)
                }
                Column {
                    visible: window.settings.fadeIdle
                    width: parent.width
                    spacing: window.theme.gap
                    Text {
                        text: "Idle transparency · " + Math.round(level.liveValue) + "%"
                        color: window.theme.fg
                        font.family: window.theme.family
                        font.pixelSize: window.theme.body
                    }
                    FadeSlider {
                        id: level
                        width: parent.width
                        setting: window.settings.transparency
                        onCommit: amount => window.change("transparency",Math.round(amount))
                    }
                    Choice {
                        theme: window.theme
                        width: parent.width
                        label: "Fade after"
                        options: [1,2,3,5,10,15,30].map(n=>({value:String(n),label:n+" s"}))
                        value: String(window.settings.fadeDelay)
                        onChanged: value => window.change("fadeDelay",Number(value))
                    }
                }
                Choice {
                    theme: window.theme
                    width: parent.width
                    label: "Widget corner"
                    options: ["bottom-left","bottom-right","top-left","top-right"].map(v =>
                        ({value:v, label:v.charAt(0).toUpperCase()+v.slice(1).replace("-"," ")}))
                    value: window.settings.dock
                    onChanged: value => window.change("dock",value)
                }
                Choice {
                    theme: window.theme
                    width: parent.width
                    label: "Recognition language"
                    options: window.languages
                    value: window.settings.language
                    onChanged: value => window.change("language",value)
                }
                CheckRow {
                    width: parent.width
                    label: "Save text history, including cancelled runs"
                    checked: window.settings.saveHistory ?? true
                    onClicked: window.change("saveHistory", !window.settings.saveHistory)
                }
                Choice {
                    theme: window.theme
                    width: parent.width
                    label: "Keep saved text for"
                    options: [{value:"1",label:"1 day"}, {value:"3",label:"3 days"},
                        {value:"7",label:"7 days"}, {value:"30",label:"30 days"}]
                    value: String(window.settings.historyDays ?? 3)
                    onChanged: value => window.change("historyDays",Number(value))
                }
                CheckRow {
                    width: parent.width
                    label: "Swipe up from bottom left"
                    checked: window.settings.swipe
                    onClicked: window.change("swipe", !window.settings.swipe)
                }
            }
        }
    }
}
