import QtQuick
import Quickshell
import "."

// A list that keeps its place while synced changes arrive. The keyboard cursor
// appears once an arrow key is used.
ListView {
    id: root
    property var items: []
    property string empty: ""
    readonly property var selected: currentIndex >= 0 && currentIndex < items.length ? items[currentIndex] : null

    clip: true
    currentIndex: -1
    highlightFollowsCurrentItem: false
    boundsBehavior: Flickable.StopAtBounds
    model: ScriptModel { values: root.items; objectProp: "id" }
    onCountChanged: if (currentIndex >= count) currentIndex = count - 1

    function step(dy) {
        if (count === 0) return
        currentIndex = currentIndex < 0 ? (dy > 0 ? 0 : count - 1) : Math.max(0, Math.min(count - 1, currentIndex + dy))
        positionViewAtIndex(currentIndex, ListView.Contain)
    }

    Label {
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.sp(8) }
        visible: root.count === 0
        dim: true
        text: root.empty
        wrapMode: Text.Wrap
    }

    Rectangle {
        anchors { right: parent.right; rightMargin: -Theme.sp(3) }
        visible: root.contentHeight > root.height + 1
        y: root.visibleArea.yPosition * root.height + root.contentY - root.originY
        parent: root.contentItem
        x: root.width - width
        width: 2
        height: Math.max(Theme.sp(16), root.visibleArea.heightRatio * root.height)
        color: Theme.track
    }
}
