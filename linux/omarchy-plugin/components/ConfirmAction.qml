import QtQuick
import "."

// For what cannot be undone: the first press asks, the second does it.
Action {
    id: root
    property string label: ""
    property string question: ""
    property string icon: ""
    property bool asking: false
    signal confirmed()

    text: asking ? question : label
    iconText: asking ? "" : icon
    tooltipText: asking ? "" : name
    foreground: asking ? Theme.alert : Theme.fg
    onClicked: { if (asking) { asking = false; confirmed() } else { asking = true; timeout.restart() } }
    onActiveFocusChanged: if (!activeFocus) asking = false
    Timer { id: timeout; interval: 4000; onTriggered: root.asking = false }
}
