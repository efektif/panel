import QtQuick
import Quickshell.Io

// State + polling sync for the panel. One instance lives in Bar.qml and is shared
// with the popup. Server is reached over Tailscale (plain HTTP or tailscale serve HTTPS).
Item {
    id: store
    visible: false

    // ---- config ----
    property string serverUrl: ""
    property string token: ""
    property string deviceId: ""
    readonly property string deviceName: "omarchy"

    // ---- synced state ----
    property int cursor: 0
    property var records: ({})        // id -> record
    property var dirty: ({})          // id -> true
    property var notices: []
    property var seenNotices: ({})
    property var serverState: ({})
    property var summary: ({})
    property string lastError: ""
    property bool connected: false

    // ---- local ----
    property string nowTitle: ""
    property string nowArtist: ""
    property string nowStatus: "Stopped"
    property string activeClass: ""
    property var usageToday: ({ date: "", activeSeconds: 0, apps: {}, games: {}, gameSessions: [] })
    property var hostStats: ({ cpu: 0, mem: 0, disk: 0 })
    property int focusRemaining: 0
    property bool focusRunning: false
    property string focusLabel: "Focus"
    property bool popupOpen: false
    property int unseenCount: 0
    property string lastClip: ""

    property bool ready: false

    signal synced()

    Component.onCompleted: {
        configProcess.running = true
        cacheProcess.running = true
    }

    // ---- config & cache via shell ----
    Process {
        id: configProcess
        command: ["sh", "-c",
            "mkdir -p \"$HOME/.config/panel\" \"$HOME/.local/share/panel\"; " +
            "echo \"URL=${PANEL_SERVER:-}\"; " +
            "echo \"TOKEN=$(cat \"$HOME/.config/panel/token\" 2>/dev/null)\"; " +
            "echo \"CONF_URL=$(sed -n 's/.*\\\"server\\\"[[:space:]]*:[[:space:]]*\\\"\\\\([^\\\"]*\\\\)\\\".*/\\\\1/p' \"$HOME/.config/panel/config.json\" 2>/dev/null | head -1)\"; " +
            "echo \"DEVICE=$(sed -n 's/.*\\\"deviceId\\\"[[:space:]]*:[[:space:]]*\\\"\\\\([^\\\"]*\\\\)\\\".*/\\\\1/p' \"$HOME/.config/panel/config.json\" 2>/dev/null | head -1)\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.split("\n")
                for (const line of lines) {
                    if (line.startsWith("URL=")) { const v = line.slice(4); if (v) store.serverUrl = v }
                    if (line.startsWith("CONF_URL=")) { const v = line.slice(9); if (v && !store.serverUrl) store.serverUrl = v }
                    if (line.startsWith("TOKEN=")) { const v = line.slice(6); if (v) store.token = v }
                    if (line.startsWith("DEVICE=")) { const v = line.slice(7); if (v) store.deviceId = v }
                }
                if (!store.serverUrl) store.serverUrl = "http://127.0.0.1:8787"
                if (!store.deviceId) {
                    store.deviceId = "omarchy-" + Math.random().toString(36).slice(2, 10)
                    persistProcess.persistDevice(store.deviceId)
                }
                store.ready = true
                store.pollAll()
            }
        }
    }

    Process {
        id: cacheProcess
        command: ["sh", "-c", "cat \"$HOME/.local/share/panel/cache.json\" 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!text.trim()) return
                try {
                    const c = JSON.parse(text)
                    store.cursor = c.cursor || 0
                    store.records = c.records || {}
                    store.seenNotices = c.seenNotices || {}
                    store.usageToday = c.usageToday || store.usageToday
                    store.focusRemaining = c.focusRemaining || 0
                    store.focusRunning = c.focusRunning || false
                    store.focusLabel = c.focusLabel || "Focus"
                } catch (e) { /* corrupt cache, ignore */ }
            }
        }
    }

    Process {
        id: persistProcess
        function saveCache() {
            const payload = JSON.stringify({
                cursor: store.cursor, records: store.records, seenNotices: store.seenNotices,
                usageToday: store.usageToday, focusRemaining: store.focusRemaining,
                focusRunning: store.focusRunning, focusLabel: store.focusLabel
            })
            const b64 = Qt.btoa(unescape(encodeURIComponent(payload)))
            command = ["sh", "-c", "printf '%s' '" + b64 + "' | base64 -d > \"$HOME/.local/share/panel/cache.json\""]
            running = true
        }
        function persistDevice(id) {
            command = ["sh", "-c", "printf '{\\\"server\\\":\\\"%s\\\",\\\"deviceId\\\":\\\"%s\\\"}' '' '" + id + "' > \"$HOME/.config/panel/config.json\""]
            running = true
        }
    }

    // ---- HTTP ----
    function api(method, path, body, cb) {
        const xhr = new XMLHttpRequest()
        xhr.open(method, store.serverUrl + path, true)
        xhr.setRequestHeader("Authorization", "Bearer " + store.token)
        if (body !== null) xhr.setRequestHeader("Content-Type", "application/json")
        xhr.timeout = 6000
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            if (xhr.status >= 200 && xhr.status < 300) {
                store.lastError = ""
                store.connected = true
                let parsed = null
                try { parsed = JSON.parse(xhr.responseText) } catch (e) {}
                if (cb) cb(parsed)
            } else {
                store.connected = false
                store.lastError = "HTTP " + xhr.status
            }
        }
        xhr.onerror = function() { store.connected = false; store.lastError = "offline" }
        xhr.ontimeout = function() { store.connected = false; store.lastError = "timeout" }
        xhr.send(body === null ? null : JSON.stringify(body))
    }

    // ---- local record helpers ----
    function nowMs() { return Date.now() }

    function mergeRecord(r) {
        const old = store.records[r.id]
        if (old && (old.updatedAt > r.updatedAt || (old.updatedAt === r.updatedAt && old.deviceId >= r.deviceId))) return
        if (old && old._dirty && !r._dirty) return
        const copy = Object.assign({}, r)
        store.records[r.id] = copy
    }

    function saveRecord(kind, id, data) {
        const rec = {
            id: id || (kind + "-" + Math.random().toString(36).slice(2, 12)),
            kind: kind,
            updatedAt: store.nowMs(),
            deleted: false,
            deviceId: store.deviceId,
            data: data
        }
        store.records[rec.id] = Object.assign({ _dirty: true }, rec)
        store.dirty[rec.id] = true
        if (kind === "setting" && id === "focus-state") applyFocusRecord(rec)
        scheduleSync()
        return rec
    }

    function deleteRecord(kind, id) {
        const rec = { id: id, kind: kind, updatedAt: store.nowMs(), deleted: true, deviceId: store.deviceId, data: {} }
        store.records[id] = Object.assign({ _dirty: true }, rec)
        store.dirty[id] = true
        scheduleSync()
    }

    function recordsOf(kind) {
        const out = []
        for (const id in store.records) {
            const r = store.records[id]
            if (r.kind === kind && !r.deleted) out.push(r)
        }
        out.sort(function(a, b) { return b.updatedAt - a.updatedAt })
        return out
    }

    function record(id) { return store.records[id] || null }

    Timer {
        id: syncTimer
        interval: 400
        repeat: false
        onTriggered: store.syncNow()
    }
    function scheduleSync() {
        syncTimer.restart()
    }

    function syncNow() {
        if (!store.ready) return
        const outgoing = []
        for (const id in store.dirty) {
            const r = store.records[id]
            if (r) outgoing.push({
                id: r.id, kind: r.kind, updatedAt: r.updatedAt, deleted: !!r.deleted,
                deviceId: r.deviceId, data: r.data
            })
        }
        if (outgoing.length > 0) {
            store.api("POST", "/api/sync/push", { deviceId: store.deviceId, records: outgoing }, function(resp) {
                const rejected = (resp && resp.rejected) || []
                for (const sent of outgoing) {
                    const cur = store.records[sent.id]
                    if (cur && cur.updatedAt === sent.updatedAt) {
                        delete store.dirty[sent.id]
                        cur._dirty = false
                    }
                    if (rejected.indexOf(sent.id) !== -1) {
                        store.cursor = 0 // refetch winner
                    }
                }
                store.pull()
            })
        } else {
            store.pull()
        }
    }

    function pull() {
        store.api("GET", "/api/sync/pull?since=" + store.cursor, null, function(resp) {
            if (!resp) return
            let changed = false
            for (const r of (resp.records || [])) {
                store.mergeRecord(r)
                changed = true
            }
            store.cursor = resp.cursor
            if (changed) {
                store.applySyncedState()
                store.synced()
            }
            persistProcess.saveCache()
        })
    }

    function applySyncedState() {
        const focus = store.records["focus-state"]
        if (focus) applyFocusRecord(focus)
    }

    // ---- polling ----
    Timer {
        id: pollTimer
        interval: 2000
        repeat: true
        running: store.ready
        onTriggered: store.pollAll()
    }

    property int pollCount: 0
    function pollAll() {
        if (!store.ready) return
        pollCount++
        store.api("GET", "/api/state", null, function(st) { if (st) store.serverState = st })
        if (pollCount % 5 === 0 || !store.connected) {
            store.api("GET", "/api/sync/pull?since=" + store.cursor, null, function(resp) {
                if (!resp) return
                for (const r of (resp.records || [])) store.mergeRecord(r)
                store.cursor = resp.cursor
                store.applySyncedState()
                store.synced()
                persistProcess.saveCache()
            })
            store.api("GET", "/api/notices", null, function(resp) {
                if (!resp) return
                store.ingestNotices(resp.notices || [])
            })
            store.api("GET", "/api/usage/summary?days=7", null, function(s) { if (s) store.summary = s })
        }
        if (store.dirtyCount() > 0) store.scheduleSync()
    }

    function dirtyCount() {
        let n = 0
        for (const k in store.dirty) n++
        return n
    }

    function ingestNotices(list) {
        store.notices = list
        let unseen = 0
        for (const n of list) {
            if (!store.seenNotices[n.id]) unseen++
        }
        store.unseenCount = unseen
        store.noticesChanged()
    }

    function markNoticesSeen() {
        for (const n of store.notices) store.seenNotices[n.id] = true
        store.unseenCount = 0
        persistProcess.saveCache()
    }

    function pushNotice(level, title, body) {
        store.api("POST", "/api/notices", { level: level, title: title, body: body }, null)
    }

    // ---- media: MPRIS via playerctl (Spotify, YouTube in browser, mpv, ...) ----
    Timer {
        id: mediaTimer
        interval: 2000
        repeat: true
        running: store.ready
        onTriggered: mediaProc.running = true
    }
    Process {
        id: mediaProc
        command: ["sh", "-c", "playerctl metadata --format '{{status}}|{{title}}|{{artist}}' 2>/dev/null | head -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim()
                if (!t) { store.nowStatus = "Stopped"; store.nowTitle = ""; store.nowArtist = ""; return }
                const parts = t.split("|")
                store.nowStatus = parts[0] || "Stopped"
                store.nowTitle = parts[1] || ""
                store.nowArtist = parts[2] || ""
            }
        }
    }
    function mediaCommand(cmd) {
        mediaCmdProc.command = ["playerctl", cmd]
        mediaCmdProc.running = true
    }
    Process { id: mediaCmdProc }

    // ---- foreground app / active hours / games + host stats ----
    Timer {
        id: activityTimer
        interval: 10000
        repeat: true
        running: store.ready
        onTriggered: { activeProc.running = true; hostProc.running = true }
    }
    Process {
        id: activeProc
        command: ["sh", "-c",
            "cls=$(hyprctl activewindow -j 2>/dev/null | sed -n 's/.*\"class\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p' | head -1); " +
            "lock=$(loginctl show-session $(loginctl show-user \"$USER\" -p Display -n 2>/dev/null | head -1) -p LockedHint 2>/dev/null | cut -d= -f2); " +
            "echo \"$cls|$lock\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split("|")
                const cls = parts[0] || ""
                const locked = parts[1] === "yes"
                store.activeClass = cls
                if (locked || !cls) return
                const d = new Date()
                const date = d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0")
                if (store.usageToday.date !== date) {
                    store.usageToday = { date: date, activeSeconds: 0, apps: {}, games: {}, gameSessions: [] }
                }
                const u = store.usageToday
                u.activeSeconds += 10
                u.apps[cls] = (u.apps[cls] || 0) + 10
                const lower = cls.toLowerCase()
                if (lower.indexOf("steam_app") !== -1 || lower.indexOf("gamescope") !== -1 || lower.indexOf("wine") !== -1 || lower.indexOf("lutris") !== -1) {
                    u.games[cls] = (u.games[cls] || 0) + 10
                }
                store.usageToday = u
                store.usageSaveCounter = (store.usageSaveCounter || 0) + 1
                if (store.usageSaveCounter >= 6) {
                    store.usageSaveCounter = 0
                    store.saveRecord("usage_day", "usage-" + store.deviceName + "-" + u.date + "-" + store.deviceId, u)
                } else {
                    persistProcess.saveCache()
                }
            }
        }
    }
    property int usageSaveCounter: 0

    Process {
        id: hostProc
        command: ["sh", "-c",
            "cpu=$(awk '/^cpu / {t=$2+$3+$4+$5+$6+$7+$8; idle=$5+$6; if (pt>0) printf \"%.0f\", (1-(idle-pidle)/(t-pt))*100; pt=t; pidle=idle}' /proc/stat 2>/dev/null); " +
            "mem=$(awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {if (t>0) printf \"%.0f\", (1-a/t)*100}' /proc/meminfo); " +
            "disk=$(df --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9'); " +
            "echo \"${cpu:-0}|${mem:-0}|${disk:-0}\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim().split("|")
                store.hostStats = { cpu: Number(p[0] || 0), mem: Number(p[1] || 0), disk: Number(p[2] || 0) }
            }
        }
    }

    // ---- clipboard ----
    Timer {
        id: clipTimer
        interval: 2000
        repeat: true
        running: store.ready
        onTriggered: clipProc.running = true
    }
    Process {
        id: clipProc
        command: ["sh", "-c", "wl-paste -n 2>/dev/null | head -c 8000"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim()
                if (!t || t.length > 8000 || t === store.lastClip) return
                store.lastClip = t
                const clips = store.recordsOf("clip")
                if (clips.length > 0 && clips[0].data.text === t) return
                store.saveRecord("clip", null, { text: t, source: store.activeClass || "wayland" })
            }
        }
    }
    function copyText(text) {
        copyProc.command = ["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", text]
        copyProc.running = true
    }
    Process { id: copyProc }

    // ---- focus ----
    function applyFocusRecord(rec) {
        const d = rec.data || {}
        store.focusLabel = d.label || "Focus"
        store.focusRunning = !!d.running
        if (store.focusRunning && d.endsAt) {
            store.focusRemaining = Math.max(0, Math.round(d.endsAt - Date.now() / 1000))
        } else {
            store.focusRemaining = d.remaining || 0
        }
    }
    Timer {
        id: focusTick
        interval: 1000
        repeat: true
        running: store.focusRunning
        onTriggered: {
            if (store.focusRemaining > 0) {
                store.focusRemaining--
                if (store.focusRemaining === 0) {
                    store.focusRunning = false
                    store.saveRecord("focus_session", null, {
                        startedAt: Date.now(), duration: 0, label: store.focusLabel, completed: true
                    })
                    store.saveFocusState()
                    notify("Focus complete", store.focusLabel + " done.")
                }
            }
        }
    }
    function startFocus(minutes) {
        store.focusRunning = true
        store.focusRemaining = Math.round(minutes * 60)
        store.saveFocusState()
    }
    function pauseFocus() {
        store.focusRunning = false
        store.saveFocusState()
    }
    function resumeFocus() {
        if (store.focusRemaining <= 0) return
        store.focusRunning = true
        store.saveFocusState()
    }
    function saveFocusState() {
        store.saveRecord("setting", "focus-state", {
            remaining: store.focusRemaining,
            endsAt: Date.now() / 1000 + store.focusRemaining,
            running: store.focusRunning,
            label: store.focusLabel
        })
    }

    // ---- AI usage files (best effort, same aliases as the Mac app) ----
    Timer {
        id: aiTimer
        interval: 60000
        repeat: true
        running: store.ready
        onTriggered: aiProc.running = true
    }
    Process {
        id: aiProc
        command: ["sh", "-c",
            "for f in \"$HOME/.codex/usage.json\" \"$HOME/.codex/limits.json\" \"$HOME/.claude/usage.json\" \"$HOME/.claude/limits.json\" \"$HOME/.local/share/opencode/usage.json\" \"$HOME/.local/share/opencode-go/usage.json\"; do " +
            "[ -f \"$f\" ] && { echo \"FILE=$f\"; cat \"$f\"; echo; }; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const blocks = text.split("FILE=")
                for (const block of blocks) {
                    if (!block.trim()) continue
                    const nl = block.indexOf("\n")
                    if (nl === -1) continue
                    const path = block.slice(0, nl)
                    let provider = ""
                    if (path.indexOf(".codex") !== -1) provider = "codex"
                    else if (path.indexOf(".claude") !== -1) provider = "claude-code"
                    else if (path.indexOf("opencode-go") !== -1) provider = "opencode-go"
                    else if (path.indexOf("opencode") !== -1) provider = "opencode"
                    if (!provider) continue
                    let obj
                    try { obj = JSON.parse(block.slice(nl + 1)) } catch (e) { continue }
                    const used = num(obj, ["tokensUsed", "tokens_used", "used_tokens", "total_tokens"])
                    const limit = num(obj, ["tokenLimit", "token_limit", "limit", "max_tokens", "max"])
                    let pct = num(obj, ["percentUsed", "percent_used", "used_percent", "utilization"])
                    if (pct === null && used !== null && limit) pct = Math.round(used / limit * 1000) / 10
                    if (pct === null && used === null) continue
                    const data = { provider: provider }
                    if (obj.plan) data.plan = String(obj.plan)
                    if (used !== null) data.tokensUsed = Math.round(used)
                    if (limit !== null) data.tokenLimit = Math.round(limit)
                    if (pct !== null) data.percentUsed = pct
                    let reset = num(obj, ["resetsAt", "resets_at", "reset_at", "reset"])
                    if (reset !== null) data.resetsAt = Math.round(reset < 100000000000 ? reset * 1000 : reset)
                    store.saveRecord("ai_usage", "ai-" + provider + "-" + store.deviceId, data)
                }
            }
        }
    }
    function num(obj, keys) {
        for (const k of keys) {
            if (typeof obj[k] === "number") return obj[k]
            if (typeof obj[k] === "string" && obj[k] !== "" && !isNaN(Number(obj[k]))) return Number(obj[k])
        }
        return null
    }

    // ---- notifications ----
    function notify(title, body) {
        notifyProc.command = ["notify-send", "-a", "Panel", title, body]
        notifyProc.running = true
    }
    Process { id: notifyProc }

    function leaveForLater() {}
}
