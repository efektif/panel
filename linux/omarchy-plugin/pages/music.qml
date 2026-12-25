import QtQuick
import QtQuick.Layouts
import qs.Ui
import "../components"
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    hint: controllable ? "space play or pause · , previous · . next" : ""

    readonly property var player: Store.player
    readonly property bool controllable: !!player && !Store.remoteActive
    readonly property string art: controllable && /^(file|https):\/\//.test(player.trackArtUrl || "") ? player.trackArtUrl : ""

    function activate() { if (controllable) player.togglePlaying(); return true }
    function key(text) {
        if (!controllable) return false
        if (text === "," && player.canGoPrevious) player.previous()
        else if (text === "." && player.canGoNext) player.next()
        else return false
        return true
    }

    ColumnLayout {
        anchors.centerIn: parent
        width: parent.width - Theme.sp(40)
        visible: Store.trackTitle === ""
        spacing: Theme.sp(6)
        Label { Layout.alignment: Qt.AlignHCenter; text: "Nothing playing" ; font.pixelSize: Theme.font.title; font.bold: true }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            dim: true
            text: "Play something in any app or browser, here or on your Mac."
            wrapMode: Text.Wrap
        }
    }

    ColumnLayout {
        anchors.fill: parent
        visible: Store.trackTitle !== ""
        spacing: Theme.sp(10)

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.sp(14)
            Rectangle {
                implicitWidth: Theme.sp(96)
                implicitHeight: Theme.sp(96)
                color: Theme.track
                Label { anchors.centerIn: parent; text: "\u{f0387}"; dim: true; font.pixelSize: Theme.font.display }
                Image {
                    anchors.fill: parent
                    source: page.art
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize: Qt.size(256, 256)
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Theme.sp(2)
                Label { Layout.fillWidth: true; text: Store.trackTitle; font.pixelSize: Theme.font.heading; font.bold: true; wrapMode: Text.Wrap; maximumLineCount: 2 }
                Label { Layout.fillWidth: true; visible: text !== ""; text: Store.trackArtist }
                Label { Layout.fillWidth: true; visible: text !== ""; dim: true; text: Store.trackAlbum }
                Label { Layout.fillWidth: true; dim: true; font.pixelSize: Theme.font.bodySmall; text: "On " + Store.trackSource; visible: Store.trackSource !== "" }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.sp(8)
            Label { text: Format.clock(Math.floor(Store.positionMs / 1000)); font.pixelSize: Theme.font.bodySmall }
            PanelSlider {
                Layout.fillWidth: true
                Accessible.name: "Track position"
                fillColor: Theme.fg
                trackColor: Theme.track
                knobColor: page.controllable && page.player.canSeek ? Theme.fg : "transparent"
                enabled: page.controllable && page.player.canSeek && Store.trackMs > 0
                maximum: Math.max(1, Store.trackMs)
                value: Math.min(maximum, Store.positionMs)
                onReleased: value => Store.seekTo(value)
            }
            Label { text: Store.trackMs > 0 ? Format.clock(Math.floor(Store.trackMs / 1000)) : "Live"; font.pixelSize: Theme.font.bodySmall }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            visible: page.controllable
            spacing: Theme.sp(10)
            Action { iconText: "\u{f04ae}"; tooltipText: "Previous track"; enabled: !!page.player && page.player.canGoPrevious; onClicked: page.player.previous() }
            Action { primary: true; iconText: Store.playing ? "\u{f03e4}" : "\u{f040a}"; text: Store.playing ? "Pause" : "Play"; Layout.preferredWidth: Theme.sp(96); onClicked: page.player.togglePlaying() }
            Action { iconText: "\u{f04ad}"; tooltipText: "Next track"; enabled: !!page.player && page.player.canGoNext; onClicked: page.player.next() }
        }

        Rule { Layout.fillWidth: true }

        // Five fixed lines with the sung one in the middle, so nothing jumps.
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: Store.lyrics.lines.length > 0
            spacing: Theme.sp(6)
            Repeater {
                model: 5
                delegate: Label {
                    required property int index
                    readonly property var line: Store.lyrics.lines[Store.lyricIndex + index - 2]
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.sp(24)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    dim: index !== 2
                    text: line ? line.text || "♪" : ""
                    font.pixelSize: index === 2 ? Theme.font.title : Theme.font.body
                    font.bold: index === 2
                }
            }
            Item { Layout.fillHeight: true }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: Store.lyrics.lines.length === 0
            spacing: Theme.sp(8)
            Label {
                Layout.fillWidth: true
                dim: true
                text: Store.lyrics.instrumental ? "Instrumental track."
                    : Store.onlineLyrics ? "No synced lyrics for this track."
                    : "Synced lyrics are looked up on lrclib.net, which receives the track title and artist."
                wrapMode: Text.Wrap
            }
            Action { visible: !Store.onlineLyrics; text: "Turn on lyrics lookup"; onClicked: Store.setConfig({ onlineLyrics: true }) }
            Item { Layout.fillHeight: true }
        }
    }
}
