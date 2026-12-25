import QtQuick
import QtQuick.Layouts
import qs.Ui
import "."

// The panel's button: reachable with Tab, named for assistive tools, and
// at least 28px tall so it is easy to hit.
Button {
    property string name: text || tooltipText
    property bool primary: false

    foreground: Theme.fg
    focusable: true
    active: primary
    bordered: text !== "" && !primary
    fontSize: Theme.font.bodySmall
    iconSize: Theme.font.icon
    horizontalPadding: text === "" ? 0 : Theme.sp(10)
    verticalPadding: 0
    implicitHeight: Theme.controlHeight
    Layout.preferredWidth: text === "" ? Theme.controlHeight : -1
    radius: Theme.radius(height)
    opacity: enabled ? 1 : 0.45
    Accessible.role: Accessible.Button
    Accessible.name: name
    Accessible.onPressAction: clicked()
}
