import QtQuick
import "."

Label {
    dim: true
    font.pixelSize: Theme.font.bodySmall
    font.bold: true
    Accessible.role: Accessible.Heading
    Accessible.name: text
}
