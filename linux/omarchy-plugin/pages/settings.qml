import QtQuick
import QtQuick.Layouts
import "../components"
import "../lib/cities.js" as Cities
import ".."

Page {
    id: page
    property string target: ""
    property bool changingCity: false
    readonly property var place: Store.prayer ? Store.prayer.location : null
    readonly property bool pro: !!Store.license && Store.license.tier === "pro"

    function open(what) { target = what || ""; if (what === "prayer") Qt.callLater(() => { scroll.contentY = Math.min(prayerTop.y, Math.max(0, scroll.contentHeight - scroll.height)); if (!place) city.forceActiveFocus() }) }
    function step(dy) {
        scroll.contentY = Math.max(0, Math.min(Math.max(0, scroll.contentHeight - scroll.height), scroll.contentY + dy * Theme.sp(48)))
        return true
    }
    function savePlace(patch) {
        const base = place || { method: "kemenag", hanafiAsr: false, ramadan: false, elevationMeters: 0 }
        Store.setPrayer(Object.assign({}, base, patch))
        changingCity = false
        city.text = ""
        page.panel.grabKeys()
    }
    function payLabel(option) {
        return option.method === "qris" ? "Pay with QRIS" : option.method === "virtual_account" ? "Pay by bank transfer"
            : option.method === "telegram" ? "Buy on Telegram" : "Pay from outside Indonesia"
    }

    Flickable {
        id: scroll
        anchors.fill: parent
        clip: true
        contentHeight: body.implicitHeight
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: body
            width: scroll.width
            spacing: Theme.sp(8)

            Heading { text: "Server" }
            Field { id: address; Layout.fillWidth: true; placeholderText: "Server address, http://100.x.y.z:8787"; text: Store.serverUrl; onAccepted: connect.clicked() }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.sp(6)
                Field { id: secret; Layout.fillWidth: true; password: true; placeholderText: Store.token ? "Token saved. Type to replace it" : "Token"; onAccepted: connect.clicked() }
                Action {
                    id: connect
                    text: "Connect"
                    onClicked: if (Store.connectTo(address.text, secret.text.trim())) { secret.text = ""; page.panel.grabKeys() }
                }
            }
            Label {
                Layout.fillWidth: true
                dim: Store.link !== "unauthorized"
                color: Store.link === "unauthorized" ? Theme.alert : Theme.dim
                wrapMode: Text.Wrap
                text: Store.link === "online" ? "Connected as " + Store.deviceId
                    : Store.link === "unauthorized" ? "The server refused this token. Enter the one it was set up with."
                    : Store.link === "setup" ? "Enter the token from your server setup to sync."
                    : Store.link === "offline" ? "Cannot reach the server. Check the address and that Tailscale is connected."
                    : "Connecting…"
            }

            Rule { Layout.fillWidth: true; Layout.topMargin: Theme.sp(6) }
            Heading { text: "Bar style" }
            Segments {
                value: Store.barStyle
                options: [{ value: "classic", label: "Classic" }, { value: "glass", label: "Glass" }, { value: "pill", label: "Pill" }, { value: "minimal", label: "Minimal" }]
                onChanged: value => Store.setConfig({ style: value })
            }
            Label { Layout.fillWidth: true; dim: true; text: "Colors follow your Omarchy theme."; font.pixelSize: Theme.font.bodySmall }

            Rule { id: prayerTop; Layout.fillWidth: true; Layout.topMargin: Theme.sp(6) }
            Heading { text: "Prayer times" }
            RowLayout {
                Layout.fillWidth: true
                visible: !!page.place && !page.changingCity
                Label { Layout.fillWidth: true; text: page.place ? page.place.city || page.place.latitude + ", " + page.place.longitude : "" }
                Action { text: "Change city"; onClicked: { page.changingCity = true; city.forceActiveFocus() } }
                Action { text: "Turn off"; onClicked: Store.setPrayer(null) }
            }
            Field {
                id: city
                Layout.fillWidth: true
                visible: !page.place || page.changingCity
                enabled: Store.online
                placeholderText: Store.online ? "City, or latitude, longitude" : "Connect to the server to set a location"
                onAccepted: if (matches.model.length > 0) page.savePlace(matches.model[0])
            }
            Repeater {
                id: matches
                model: city.visible ? Cities.search(city.text, Store.localZone) : []
                delegate: ListRow {
                    id: match
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: Theme.sp(30)
                    name: "Use " + modelData.city
                    onClicked: page.savePlace(modelData)
                    RowLayout {
                        anchors.fill: parent
                        Label { Layout.fillWidth: true; text: match.modelData.city }
                        Label { dim: true; text: match.modelData.timezone }
                    }
                }
            }
            Label { visible: city.visible && city.text.trim() !== "" && matches.count === 0; dim: true; Layout.fillWidth: true; wrapMode: Text.Wrap; text: "City not listed. Enter its latitude, longitude instead." }
            Segments {
                visible: !!page.place
                value: page.place ? page.place.method : ""
                options: [{ value: "kemenag", label: "Kemenag" }, { value: "mwl", label: "MWL" }, { value: "isna", label: "ISNA" }, { value: "umm_al_qura", label: "Umm al-Qura" }]
                onChanged: value => page.savePlace({ method: value })
            }
            SwitchRow { Layout.fillWidth: true; visible: !!page.place; label: "Later Asr (Hanafi)"; checked: !!page.place && !!page.place.hanafiAsr; onToggled: page.savePlace({ hanafiAsr: !page.place.hanafiAsr }) }
            SwitchRow { Layout.fillWidth: true; visible: !!page.place && page.place.method === "umm_al_qura"; label: "Ramadan Isha"; detail: "120 minutes after Maghrib instead of 90"; checked: !!page.place && !!page.place.ramadan; onToggled: page.savePlace({ ramadan: !page.place.ramadan }) }

            Rule { Layout.fillWidth: true; Layout.topMargin: Theme.sp(6) }
            Heading { text: "Sharing" }
            SwitchRow { Layout.fillWidth: true; label: "Keep clipboard history"; detail: "Copied text goes to your server and devices"; checked: Store.captureClips; onToggled: Store.setConfig({ captureClips: !Store.captureClips }) }
            SwitchRow { Layout.fillWidth: true; label: "Share now playing"; detail: "Shows this machine's track on your other devices"; checked: Store.shareMedia; onToggled: Store.setConfig({ shareMedia: !Store.shareMedia }) }
            SwitchRow { Layout.fillWidth: true; label: "Look up synced lyrics"; detail: "Sends track title and artist to lrclib.net"; checked: Store.onlineLyrics; onToggled: Store.setConfig({ onlineLyrics: !Store.onlineLyrics }) }

            Rule { Layout.fillWidth: true; Layout.topMargin: Theme.sp(6) }
            Heading { text: "Plan" }
            Label { visible: !Store.license; dim: true; text: "Your plan loads once the server is reachable." }
            Label {
                Layout.fillWidth: true
                visible: !!Store.license
                wrapMode: Text.Wrap
                text: !Store.license ? "" : page.pro ? "Pro, with " + Store.license.clipboardLimit + " snippets of history."
                    : "Free, with sync on every device and " + Store.license.clipboardLimit + " snippets. Pro keeps 2000."
            }
            Flow {
                Layout.fillWidth: true
                visible: !!Store.license && !page.pro && Store.checkout.length > 0
                spacing: Theme.sp(6)
                Repeater {
                    model: Store.checkout
                    delegate: Action {
                        required property var modelData
                        text: page.payLabel(modelData)
                        tooltipText: modelData.provider === "piti.id" ? "Opens piti.id" : modelData.provider === "telegram" ? "Opens t.me" : "Opens the checkout page"
                        onClicked: Store.openUrl(modelData.url)
                    }
                }
            }

            Rule { Layout.fillWidth: true; Layout.topMargin: Theme.sp(6) }
            RowLayout {
                Layout.fillWidth: true
                Label { Layout.fillWidth: true; dim: true; text: Store.updateNote || "Updates install once a day"; wrapMode: Text.Wrap }
                Action { text: "Check for updates"; enabled: !Store.updating; onClicked: Store.checkUpdates() }
            }
        }
    }
}
