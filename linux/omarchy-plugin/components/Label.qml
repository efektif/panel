import QtQuick
import "."

Text {
    property bool dim: false
    textFormat: Text.PlainText
    color: dim ? Theme.dim : Theme.fg
    font.family: Theme.family
    font.pixelSize: Theme.font.body
    elide: Text.ElideRight
}
