import QtQuick
import "."
import "../lib/qr.js" as Qr

// Always black on white with its quiet zone: phones read it on any theme.
Rectangle {
    id: root
    property string text: ""
    readonly property var grid: text ? Qr.encode(text) : null
    color: "#ffffff"
    Accessible.role: Accessible.Graphic
    Accessible.name: "QR code for the upload link"
    onGridChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (!root.grid) return
            const n = root.grid.length, unit = Math.floor(width / (n + 8)), edge = Math.floor((width - unit * n) / 2)
            ctx.fillStyle = "#000000"
            for (let y = 0; y < n; y++)
                for (let x = 0; x < n; x++)
                    if (root.grid[y][x]) ctx.fillRect(edge + x * unit, edge + y * unit, unit, unit)
        }
    }
}
