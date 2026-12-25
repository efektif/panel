pragma Singleton
import QtQuick
import qs.Commons as Commons
import ".."

// Omarchy's palette, plus the shape the chosen bar style gives controls.
QtObject {
    readonly property color fg: Commons.Color.popups.text
    readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.72)
    readonly property color line: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
    readonly property color hover: Commons.Style.hoverFillFor(fg, Commons.Color.accent)
    readonly property color track: Qt.rgba(fg.r, fg.g, fg.b, 0.16)
    readonly property color alert: Commons.Color.urgent
    readonly property color warn: Commons.Color.warning
    readonly property string family: Commons.Style.font.family
    readonly property var font: Commons.Style.font
    readonly property bool round: Store.barStyle === "pill" || Store.barStyle === "glass"
    readonly property bool ruled: Store.barStyle !== "minimal"
    readonly property int rowHeight: sp(34)
    readonly property int controlHeight: sp(28)

    function sp(px) { return Commons.Style.space(px) }
    function radius(height) { return round ? Math.min(height / 2, sp(14)) : Commons.Style.cornerRadius }
    function ms(value) { return Commons.Style.duration(value) }
}
