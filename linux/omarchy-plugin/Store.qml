pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import "lib/alerts.js" as Alerts
import "lib/capture.js" as Capture
import "lib/format.js" as Format
import "lib/lrc.js" as Lrc

// Everything the panel knows: synced records, the shared workspace state and
// this machine's own readings. A bar exists per monitor, so this is a singleton:
// one poller, one clipboard watcher and one cache writer however many bars show it.
Singleton {
    id: store

    readonly property string home: Quickshell.env("HOME")

    // ---- connection ----
    property var config: ({})
    property string serverUrl: ""
    property string token: ""
    property string deviceId: ""
    // setup | connecting | online | offline | unauthorized
    property string link: "connecting"
    readonly property bool online: link === "online"
    property real lastSyncAt: 0
    property string flash: ""
    property bool ready: false

    // Set by the bar widget; an open panel polls faster than a closed one.
    property int openPanels: 0
    readonly property bool panelOpen: openPanels > 0

    // ---- preferences kept on this machine ----
    readonly property string barStyle: ["classic", "glass", "pill", "minimal"].indexOf(config.style) !== -1 ? config.style : "classic"
    readonly property bool captureClips: config.captureClips !== false
    readonly property bool shareMedia: config.shareMedia !== false
    readonly property bool onlineLyrics: config.onlineLyrics === true

    // ---- records ----
    property int cursor: 0
    property var records: ({})        // id -> record
    property var dirty: ({})          // id -> true
    property int rev: 0               // bumped after records change in place
    property bool pushInFlight: false
    readonly property var tasks: recordsOf("task", rev).sort((a, b) =>
        (!!a.data.done - !!b.data.done) || (!!b.data.pinned - !!a.data.pinned)
        || (rank(b) - rank(a)) || (b.updatedAt - a.updatedAt))
    readonly property int openTasks: tasks.filter(t => !t.data.done).length
    readonly property var notes: recordsOf("note", rev).sort(byPin)
    readonly property var clips: recordsOf("clip", rev)
        .filter(c => !c.data.expiresAt || c.data.expiresAt > nowMs()).sort(byPin)

    function byPin(a, b) { return (!!b.data.pinned - !!a.data.pinned) || (b.updatedAt - a.updatedAt) }
    function rank(t) { return t.data.priority === "high" ? 2 : t.data.priority === "low" ? 0 : 1 }

    // ---- server ----
    property var serverState: ({})
    property real serverStateAt: 0
    property var notices: []
    property var seenNotices: ({})
    readonly property var snoozes: Alerts.active(serverState.snoozes, minute)
    // Muted alerts stay in the list but never call for attention.
    readonly property var unseen: notices.filter(n => !seenNotices[n.id] && !Alerts.isMuted(snoozes, n.rule, minute))
    // An older server sends neither list, and is not offered what it cannot do.
    readonly property bool canMute: online && !!serverState.snoozes
    readonly property var services: Alerts.services(serverState.services)
    readonly property bool alerting: unseen.some(n => n.level === "alert")
    readonly property bool warning: unseen.some(n => n.level === "warn")
    property var summary: ({})
    property var license: null
    property var checkout: []

    // ---- focus ----
    property var focus: ({ mode: "idle", revision: 0, durationSeconds: 0, remainingMs: 0, endsAt: null, sessionsToday: 0, dailyGoal: 4 })
    property real focusAnchor: 0
    property int focusSeconds: 0
    readonly property bool focusActive: focus.mode !== "idle"
    readonly property bool focusRunning: focusActive && !!focus.endsAt

    // ---- prayer ----
    property var prayer: null
    property bool prayerKnown: false
    property int prayerOffset: 0      // minutes east of UTC at the saved location
    property string localZone: ""
    property real minute: Date.now()
    readonly property var nextPrayer: Format.nextPrayer(prayer, minute)

    // ---- shelf and Phone Drop ----
    property var files: []
    property bool filesKnown: false
    property string transfer: ""
    property var saved: ({})          // file id -> path it was downloaded to
    property var drop: null
    property var dropBefore: ({})
    property bool dropBusy: false
    property string dropError: ""
    readonly property var dropped: drop ? files.filter(f => !dropBefore[f.id]) : []

    // ---- this machine ----
    property string activeClass: ""
    property var usageToday: ({ date: "", activeSeconds: 0, apps: {}, games: {}, gameSessions: [] })
    property var host: ({ cpu: 0, mem: 0, disk: 0 })
    property var cpuSample: null

    function nowMs() { return Date.now() }

    function say(text) {
        if (!/deleted\.$/.test(text)) undo = null
        flash = text
        flashTimer.restart()
    }
    Timer { id: flashTimer; interval: 4000; onTriggered: { store.flash = ""; store.undo = null } }

    function notify(title, body) {
        Quickshell.execDetached(["notify-send", "-a", "Panel", title, body])
    }

    function openUrl(url) {
        if (/^https:\/\//.test(url)) Quickshell.execDetached(["xdg-open", url])
    }

    // ---------------------------------------------------------------- startup

    Component.onCompleted: boot.running = true

    Process {
        id: boot
        command: ["sh", "-c", `
            umask 077
            mkdir -p "$HOME/.config/panel" "$HOME/.local/share/panel"
            chmod 700 "$HOME/.local/share/panel"
            touch "$HOME/.local/share/panel/cache.json"
            chmod 600 "$HOME/.local/share/panel/cache.json"
            printf '%s\\036' "\${PANEL_TOKEN:-$(cat "$HOME/.config/panel/token" 2>/dev/null)}"
            cat "$HOME/.config/panel/config.json" 2>/dev/null
            printf '\\036%s\\036' "$(timedatectl show -p Timezone --value 2>/dev/null)"
            cat "$HOME/.local/share/panel/cache.json"`]
        stdout: StdioCollector {
            onStreamFinished: {
                const part = text.split("\x1e")
                store.token = (part[0] || "").trim()
                try { store.config = JSON.parse(part[1]) || {} } catch (e) { store.config = {} }
                store.localZone = (part[2] || "").trim()
                store.loadCache(part[3] || "")
                store.serverUrl = String(Quickshell.env("PANEL_SERVER") || store.config.server || "http://127.0.0.1:8787").replace(/\/+$/, "")
                store.deviceId = store.config.deviceId || ""
                if (!store.deviceId) {
                    store.deviceId = "omarchy-" + Math.random().toString(36).slice(2, 10)
                    store.setConfig({ deviceId: store.deviceId })
                }
                store.link = store.token ? "connecting" : "setup"
                store.ready = true
                store.tick()
            }
        }
    }

    FileView { id: configFile; path: store.home + "/.config/panel/config.json"; preload: false; printErrors: false }
    FileView { id: cacheFile; path: store.home + "/.local/share/panel/cache.json"; preload: false; printErrors: false }

    function setConfig(patch) {
        config = Object.assign({}, config, patch)
        configFile.setText(JSON.stringify(config, null, 2) + "\n")
    }

    function loadCache(text) {
        let c
        try { c = JSON.parse(text) } catch (e) { return }
        cursor = c.cursor || 0
        records = c.records || {}
        const pending = {}
        for (const id in records) if (records[id]._dirty) pending[id] = true
        dirty = pending
        seenNotices = c.seenNotices || {}
        usageToday = c.usageToday || usageToday
        if (c.prayer) prayer = c.prayer
        rev++
    }

    Timer {
        id: cacheTimer
        interval: 1000
        onTriggered: cacheFile.setText(JSON.stringify({
            cursor: store.cursor, records: store.records, seenNotices: store.seenNotices,
            usageToday: store.usageToday, prayer: store.prayer
        }))
    }
    function saveCache() { if (!cacheTimer.running) cacheTimer.start() }

    function connectTo(url, newToken) {
        const clean = String(url || "").trim().replace(/\/+$/, "")
        if (!/^https?:\/\/[^\s\/]+/.test(clean)) { say("Enter a server address starting with http:// or https://"); return false }
        setConfig({ server: clean })
        if (newToken && newToken !== token) {
            tokenProc.environment = { PANEL_NEW_TOKEN: newToken }
            tokenProc.running = true
            token = newToken
        }
        // Another server numbers its changes from its own zero.
        if (clean !== serverUrl) { cursor = 0; filesKnown = false; prayerKnown = false; license = null }
        serverUrl = clean
        generation++
        jobs = ({})
        failures = 0
        retryAt = 0
        pushInFlight = false
        link = token ? "connecting" : "setup"
        beat = 0
        tick()
        return true
    }
    Process {
        id: tokenProc
        command: ["sh", "-c", "umask 077; printf '%s' \"$PANEL_NEW_TOKEN\" > \"$HOME/.config/panel/token\"; chmod 600 \"$HOME/.config/panel/token\""]
    }

    // ------------------------------------------------------------------- HTTP

    property var jobs: ({})           // "METHOD path" -> { xhr, at }
    property int generation: 0
    property int failures: 0
    property real retryAt: 0

    // cb(ok, status, body). Identical reads already on their way are not repeated.
    function request(method, path, body, cb) {
        const key = method + " " + path
        if (method === "GET" && jobs[key]) return
        const xhr = new XMLHttpRequest()
        const mine = generation
        const job = { xhr: xhr, at: nowMs(), done: false, finish: null }
        job.finish = function(status, text) {
            if (job.done) return
            job.done = true
            if (jobs[key] === job) delete jobs[key]
            if (mine !== generation) return
            let data = null
            try { data = JSON.parse(text) } catch (e) {}
            // Something else may be answering at this address: only a Panel reply connects.
            if (status === 401) { link = "unauthorized"; retryAt = nowMs() + 30000 }
            else if (status === 0 || (link !== "online" && !(path === "/api/focus" && data && data.mode))) linkDown()
            else linkUp()
            if (cb) cb(status >= 200 && status < 300, status, data)
        }
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE) job.finish(xhr.status, xhr.responseText)
        }
        jobs[key] = job
        xhr.open(method, serverUrl + path, true)
        xhr.setRequestHeader("Authorization", "Bearer " + token)
        if (body === null) xhr.send()
        else {
            xhr.setRequestHeader("Content-Type", "application/json")
            xhr.send(JSON.stringify(body))
        }
    }

    // QML's XMLHttpRequest has no timeout of its own.
    function dropStuckRequests() {
        for (const key in jobs) {
            const job = jobs[key]
            if (nowMs() - job.at < 8000) continue
            job.xhr.abort()
            job.finish(0, "")
        }
    }

    function linkUp() {
        failures = 0
        retryAt = 0
        const returning = link !== "online"
        link = "online"
        if (returning) { beat = 0; Qt.callLater(tick) }
    }

    // One lost request is not an outage: say so only after the second.
    function linkDown() {
        failures++
        retryAt = nowMs() + Math.min(30000, 1000 * Math.pow(2, failures))
        if (failures >= 2) link = "offline"
    }

    function retryNow() {
        failures = 0
        retryAt = 0
        beat = 0
        if (link !== "setup") link = "connecting"
        tick()
    }

    // ---------------------------------------------------------------- polling

    property int beat: 0
    Timer { interval: 2000; repeat: true; running: store.ready; onTriggered: store.tick() }

    function tick() {
        minute = nowMs()
        dropStuckRequests()
        if (!ready || !token || nowMs() < retryAt) return
        if (link !== "online") { fetchFocus(); return }
        const every = n => beat % n === 0
        if (panelOpen || focusActive || every(3)) fetchFocus()
        if (panelOpen || every(5)) fetchState()
        if (panelOpen || every(3)) syncNow()
        if (panelOpen || every(5)) fetchFiles()
        if (every(5)) {
            request("GET", "/api/notices", null, (ok, status, data) => { if (ok && data) notices = data.notices || [] })
            request("GET", "/api/media", null, (ok, status, data) => { if (ok) { remote = data; remoteAnchor = nowMs() } })
        }
        if (every(panelOpen ? 5 : 30) || (prayer && prayer.nextPrayer && prayer.nextPrayer.at <= nowMs())) fetchPrayer()
        if (every(30)) request("GET", "/api/usage/summary?days=7", null, (ok, status, data) => { if (ok && data) summary = data })
        if (every(150)) {
            request("GET", "/api/license", null, (ok, status, data) => { if (ok && data) license = data })
            request("GET", "/api/checkout", null, (ok, status, data) => { if (ok && data) checkout = data.options || [] })
        }
        beat++
    }

    // ----------------------------------------------------- readings and mutes

    property int muteChanges: 0
    function fetchState() {
        const before = muteChanges
        request("GET", "/api/state", null, (ok, status, data) => {
            // A reading asked for before a mute changed would undo it on screen.
            if (ok && data && before === muteChanges) { serverState = data; serverStateAt = nowMs() }
        })
    }

    function mute(rule, seconds) {
        request("POST", "/v1/alerts/snooze", { rule: rule, durationSeconds: seconds }, (ok, status, data) => {
            if (ok && data) setSnooze(rule, data.until)
            else say("Could not mute alerts. Try again.")
        })
    }
    function unmute(rule) {
        request("DELETE", "/v1/alerts/snooze/" + encodeURIComponent(rule), null, ok => {
            if (ok) setSnooze(rule, 0)
            else say("Could not unmute alerts. Try again.")
        })
    }
    function setSnooze(rule, until) {
        muteChanges++
        const rest = (serverState.snoozes || []).filter(s => s.rule !== rule)
        serverState = Object.assign({}, serverState, { snoozes: until ? rest.concat([{ rule: rule, until: until }]) : rest })
    }

    // ------------------------------------------------------------ record sync
    // store-sync.tla.ts models saveRecord, syncNow, pull and mergeRecord.

    function recordsOf(kind, revision) {
        const out = []
        for (const id in records) if (records[id].kind === kind && !records[id].deleted) out.push(records[id])
        return out
    }

    // True when the record was taken.
    function mergeRecord(r) {
        const old = records[r.id]
        // A clipboard tombstone is final, even over a newer edit of ours.
        const wiped = r.kind === "clip" && r.deleted
        if (old && !wiped) {
            if (old.updatedAt > r.updatedAt || (old.updatedAt === r.updatedAt && old.deviceId >= r.deviceId)) return false
            if (old._dirty) return false
        }
        if (old && wiped && old.deleted && !old._dirty) return false
        if (wiped) delete dirty[r.id]
        records[r.id] = Object.assign({}, r)
        return true
    }

    function put(rec) {
        const old = records[rec.id]
        // An edited capture is still one the server may not have. A deleted one is not wanted there.
        records[rec.id] = Object.assign({ _dirty: true }, old && old._capture && !rec.deleted ? { _capture: old._capture } : {}, rec)
        dirty[rec.id] = true
        rev++
        saveCache()
        syncTimer.restart()
        return rec
    }

    function newId(kind) { return kind + "-" + nowMs().toString(36) + Math.random().toString(36).slice(2, 10) }

    function saveRecord(kind, id, data) {
        const old = id ? records[id] : null
        return put({
            id: id || newId(kind),
            kind: kind, updatedAt: Math.max(nowMs(), old ? old.updatedAt + 1 : 0),
            deleted: false, deviceId: deviceId, data: data
        })
    }

    function deleteRecord(kind, id) {
        const old = records[id]
        put({ id: id, kind: kind, updatedAt: Math.max(nowMs(), old ? old.updatedAt + 1 : 0), deleted: true, deviceId: deviceId, data: {} })
    }

    readonly property string keptHere: "Saved on this device"

    // Kept here at once, whatever the connection. False when there was nothing to save.
    function capture(kind, text) {
        const data = Capture.parse(kind, text), now = nowMs()
        if (!data) return false
        put({ id: newId(kind), kind: kind, updatedAt: now, deleted: false, deviceId: deviceId, data: data, _capture: now })
        say(keptHere)
        return true
    }

    // Asking again with the same ID returns the item instead of adding a second one.
    function sendCapture(rec) {
        const capturedAt = rec._capture
        pushInFlight = true
        request("POST", "/v1/capture", Capture.request(rec), (ok, status, data) => {
            pushInFlight = false
            if (status === 0 || status === 401 || (ok && !(data && data.record))) return // still queued
            if (ok) {
                const next = Capture.settle(records[rec.id], capturedAt, data.record, deviceId)
                records[rec.id] = Object.assign({}, next.record, { _dirty: next.dirty })
                if (next.dirty) dirty[rec.id] = true
                else delete dirty[rec.id]
                if (flash === keptHere) say(rec.kind === "task" ? "Task added." : "Note added.")
            } else if (records[rec.id]) delete records[rec.id]._capture // the ordinary sync takes it, under the same ID
            rev++
            saveCache()
            syncNow()
        })
    }

    // Deleting a task or note takes one press, so it can be taken back.
    property var undo: null
    function removeRecord(rec, what) {
        undo = rec
        deleteRecord(rec.kind, rec.id)
        say(what + " deleted.")
    }
    function undoRemove() {
        if (!undo) return
        saveRecord(undo.kind, undo.id, undo.data)
        flash = ""
        undo = null
    }

    function patchRecord(rec, patch) { return saveRecord(rec.kind, rec.id, Object.assign({}, rec.data, patch)) }

    Timer { id: syncTimer; interval: 400; onTriggered: store.syncNow() }

    function syncNow() {
        if (!ready || !token || pushInFlight || nowMs() < retryAt) return
        const outgoing = []
        for (const id in dirty) {
            const r = records[id]
            if (r && r._capture) { sendCapture(r); return }
            if (r) outgoing.push({ id: r.id, kind: r.kind, updatedAt: r.updatedAt, deleted: !!r.deleted, deviceId: r.deviceId, data: r.data })
        }
        if (outgoing.length === 0) { pull(); return }
        pushInFlight = true
        const mine = generation
        request("POST", "/api/sync/push", { deviceId: deviceId, records: outgoing }, (ok, status, data) => {
            pushInFlight = false
            if (!ok) {
                if (status === 400) say("The server refused a change. It is kept on this machine.")
                return
            }
            const rejected = (data && data.rejected) || []
            for (const sent of outgoing) {
                const cur = records[sent.id]
                if (cur && cur.updatedAt === sent.updatedAt) {
                    delete dirty[sent.id]
                    cur._dirty = false
                }
                if (rejected.indexOf(sent.id) !== -1) cursor = 0 // refetch winner
            }
            saveCache()
            pull()
        })
    }

    function pull() {
        request("GET", "/api/sync/pull?since=" + cursor, null, (ok, status, data) => {
            if (!ok || !data) return
            lastSyncAt = nowMs()
            let changed = false
            for (const r of (data.records || [])) if (mergeRecord(r)) changed = true
            if (changed) rev++
            if (changed || data.cursor !== cursor) { cursor = data.cursor; saveCache() }
        })
    }

    function markNoticesSeen() {
        if (!notices.some(n => !seenNotices[n.id])) return
        const seen = {}
        for (const n of notices) seen[n.id] = true
        seenNotices = seen
        saveCache()
    }

    // ------------------------------------------------------------------ focus

    function fetchFocus() {
        request("GET", "/api/focus", null, (ok, status, data) => { if (ok && data) applyFocus(data) })
    }

    function applyFocus(next) {
        // A timer started while offline keeps running here unless the shared one is in use.
        if (focus.local && focusActive && next.mode === "idle") return
        const finished = focusRunning && !focus.local && next.mode === "idle" && focusLeft() <= 1500
        const was = focus.mode
        focus = next
        focusAnchor = nowMs()
        focusSeconds = Math.ceil(focusLeft() / 1000)
        if (finished) announce(was)
    }

    function focusLeft() {
        return Math.max(0, focus.remainingMs - (focus.endsAt ? nowMs() - focusAnchor : 0))
    }

    function announce(mode) {
        if (mode === "focus") notify("Focus complete", focus.sessionsToday + " of " + focus.dailyGoal + " sessions today.")
        else notify(Format.modeLabel(mode) + " over", "Ready for the next focus session.")
    }

    Timer {
        interval: 250
        repeat: true
        running: store.focusRunning
        onTriggered: {
            const left = store.focusLeft()
            store.focusSeconds = Math.ceil(left / 1000)
            if (left > 0) return
            if (store.focus.local) store.finishLocalFocus()
            else store.fetchFocus()
        }
    }

    function startFocus(mode, seconds) { focusCommand({ action: "start", mode: mode, durationSeconds: seconds || Format.modeSeconds(mode) }) }
    function pauseFocus() { focusCommand({ action: "pause" }) }
    function resumeFocus() { focusCommand({ action: "start" }) }
    function resetFocus() { focusCommand({ action: "reset" }) }
    function finishFocus() { focusCommand({ action: "complete" }) }
    function setGoal(goal) { if (goal >= 1 && goal <= 100) focusCommand({ action: "set_goal", dailyGoal: goal }) }
    function toggleFocus(mode) {
        if (focusRunning) pauseFocus()
        else if (focusActive) resumeFocus()
        else startFocus(mode || "focus")
    }

    function focusCommand(command, retried) {
        if (!online || focus.local) { localFocusCommand(command); return }
        const before = focus.mode
        request("POST", "/api/focus", Object.assign({ expectedRevision: focus.revision }, command), (ok, status, data) => {
            if (ok && data) { applyFocus(data); return }
            if (status === 409 && data) {
                applyFocus(data)
                // Only the revision moved on: the command still means the same thing.
                if (!retried && data.mode === before) focusCommand(command, true)
                else say("The timer was changed on another device.")
            } else if (status !== 0) fetchFocus()
        })
    }

    function localFocusCommand(c) {
        const left = focusLeft()
        const next = Object.assign({}, focus, { local: true })
        if (c.action === "start" && c.mode && !focusActive) {
            next.mode = c.mode
            next.durationSeconds = c.durationSeconds
            next.remainingMs = c.durationSeconds * 1000
            next.endsAt = nowMs() + next.remainingMs
        } else if (c.action === "start" && focusActive) { next.remainingMs = left; next.endsAt = nowMs() + left }
        else if (c.action === "pause") { next.remainingMs = left; next.endsAt = null }
        else if (c.action === "reset") { next.mode = "idle"; next.remainingMs = 0; next.endsAt = null; next.local = false }
        else if (c.action === "complete") { finishLocalFocus(); return }
        else { say("Connect to the server to change the daily goal."); return }
        focus = next
        focusAnchor = nowMs()
        focusSeconds = Math.ceil(focusLeft() / 1000)
    }

    function finishLocalFocus() {
        const was = focus.mode, seconds = focus.durationSeconds - Math.round(focusLeft() / 1000)
        focus = Object.assign({}, focus, {
            local: false, mode: "idle", endsAt: null, remainingMs: 0,
            sessionsToday: focus.sessionsToday + (was === "focus" ? 1 : 0)
        })
        if (was === "focus") saveRecord("focus_session", null, { startedAt: nowMs() - seconds * 1000, duration: seconds, label: "Focus", completed: true })
        announce(was)
    }

    // ----------------------------------------------------------------- prayer

    function applyPrayer(data) {
        prayer = data
        prayerKnown = true
        saveCache()
    }
    function fetchPrayer() { request("GET", "/api/prayer", null, (ok, status, data) => { if (ok) applyPrayer(data) }) }
    function setPrayer(location) {
        if (!online) { say("Connect to the server to change prayer times."); return }
        request("PUT", "/api/prayer", location, (ok, status, data) => {
            if (ok) applyPrayer(data)
            else say("That location was not accepted.")
        })
    }

    // Prayer times read in the location's own time zone, whatever this machine uses.
    readonly property string prayerZone: prayer && prayer.location ? prayer.location.timezone : ""
    readonly property string prayerDay: prayer ? prayer.date : ""
    onPrayerZoneChanged: readOffset()
    onPrayerDayChanged: readOffset()
    function readOffset() {
        if (!prayerZone) return
        offsetProc.environment = { TZ: prayerZone }
        offsetProc.running = true
    }
    Process {
        id: offsetProc
        command: ["date", "+%z"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /^([+-])(\d\d)(\d\d)/.exec(text)
                if (m) store.prayerOffset = (m[1] === "-" ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3]))
            }
        }
    }
    function prayerTime(ms) { return Format.zonedTime(ms, prayerOffset) }

    // ------------------------------------------------------------------ shelf

    function fetchFiles() {
        request("GET", "/api/shelf", null, (ok, status, data) => {
            if (!ok || !data) return
            filesKnown = true
            const next = data.files || []
            if (next.map(f => f.id).join() !== files.map(f => f.id).join()) files = next
        })
    }

    function deleteFile(id) {
        files = files.filter(f => f.id !== id)
        request("DELETE", "/api/shelf/" + id, null, (ok, status) => { if (!ok && status !== 404) say("Could not delete the file."); fetchFiles() })
    }

    property var uploads: []
    function pickFiles() { if (!pickProc.running) pickProc.running = true }
    readonly property bool picking: pickProc.running
    Process {
        id: pickProc
        command: ["omarchy-file-select", "--title", "Add to shelf", "--multiple"]
        stdout: StdioCollector {
            onStreamFinished: {
                const paths = text.split("\n").filter(p => p.startsWith("/"))
                if (paths.length === 0) return
                store.uploads = store.uploads.concat(paths)
                store.uploadNext()
            }
        }
    }
    function uploadNext() {
        if (uploadProc.running || uploads.length === 0) return
        const path = uploads[0]
        uploads = uploads.slice(1)
        transfer = "Uploading " + path.split("/").pop()
        uploadProc.environment = {
            PANEL_T: token, PANEL_U: serverUrl + "/api/shelf",
            PANEL_F: "file=@\"" + path.replace(/(["\\])/g, "\\$1") + "\""
        }
        uploadProc.running = true
    }
    // The token goes in on stdin: arguments are readable by every process.
    Process {
        id: uploadProc
        command: ["sh", "-c", "printf 'Authorization: Bearer %s\\n' \"$PANEL_T\" | curl -sS -m 180 -o /dev/null -w '%{http_code}' -H @- -F \"$PANEL_F\" \"$PANEL_U\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const status = Number(text.trim())
                store.transfer = ""
                store.say(status === 201 ? "Added to the shelf."
                    : status === 413 ? "Files can be up to 10 MB."
                    : status === 415 ? "Only images, PDF, ZIP, video and text files are accepted."
                    : status === 429 ? "Too many uploads. Try again in a minute."
                    : status === 507 ? "The shelf is full. Delete a file first."
                    : "Upload failed. Check the connection and try again.")
                store.fetchFiles()
            }
        }
        onExited: store.uploadNext()
    }

    function downloadFile(file) {
        if (saved[file.id]) { Quickshell.execDetached(["xdg-open", saved[file.id]]); return }
        if (downloadProc.running) return
        transfer = "Downloading " + file.name
        downloadProc.fileId = file.id
        downloadProc.environment = {
            PANEL_T: token, PANEL_U: serverUrl + "/api/shelf/" + encodeURIComponent(file.id),
            PANEL_N: String(file.name).replace(/[\/\x00-\x1f]/g, "_").replace(/^[.-]+/, "") || "file"
        }
        downloadProc.running = true
    }
    Process {
        id: downloadProc
        property string fileId: ""
        command: ["sh", "-c", `
            dir=$(xdg-user-dir DOWNLOAD 2>/dev/null); dir=\${dir:-$HOME/Downloads}; mkdir -p "$dir"
            dest=$dir/$PANEL_N; n=1
            while [ -e "$dest" ]; do dest="$dir/$n-$PANEL_N"; n=$((n + 1)); done
            printf 'Authorization: Bearer %s\\n' "$PANEL_T" | curl -fsS -m 180 -H @- -o "$dest" "$PANEL_U" && printf '%s' "$dest"`]
        stdout: StdioCollector {
            onStreamFinished: {
                store.transfer = ""
                if (!text) { store.say("Download failed. The file may have expired."); store.fetchFiles(); return }
                const next = Object.assign({}, store.saved)
                next[downloadProc.fileId] = text
                store.saved = next
                store.say("Saved to " + text.replace(store.home, "~"))
            }
        }
    }

    function createDrop(uses) {
        if (dropBusy) return
        dropBusy = true
        dropError = ""
        const before = {}
        for (const f of files) before[f.id] = true
        request("POST", "/api/phone-drop/tokens", { maxUses: uses }, (ok, status, data) => {
            dropBusy = false
            if (ok && data) {
                dropBefore = before
                // The lifetime is measured here, so a skewed server clock cannot shorten it.
                drop = { url: data.uploadUrl, until: nowMs() + 300000, uses: data.maxUses, maxBytes: data.maxFileBytes }
            } else dropError = status === 503 ? "Phone Drop is off. Set phone_drop_origin in the server config to an address your phone can open."
                : status === 429 ? "Too many links. Try again in a minute."
                : "Could not create a link. Check the connection and try again."
        })
    }

    // -------------------------------------------------------------- clipboard

    property var ignoredClips: ({})
    property bool clipPrimed: false

    // Emits one JSON line per copy: the text, or null for anything to leave alone.
    Process {
        id: clipWatch
        running: store.ready && store.captureClips
        command: ["wl-paste", "--type", "text", "--watch", "sh", "-c",
            "case $CLIPBOARD_STATE in nil|clear|sensitive) echo null; exit;; esac; " +
            "if wl-paste --list-types 2>/dev/null | grep -qx x-kde-passwordManagerHint; then echo null; exit; fi; " +
            "head -c 32001 | jq -Rsc ."]
        onStarted: { store.clipPrimed = false; clipPrimeTimer.restart() }
        onExited: if (store.captureClips) clipRestart.restart()
        stdout: SplitParser {
            onRead: line => {
                let text = null
                try { text = JSON.parse(line) } catch (e) {}
                // wl-paste starts by repeating what was already on the clipboard.
                if (!store.clipPrimed) { store.clipPrimed = true; return }
                if (typeof text === "string") store.addClip(text)
            }
        }
    }
    Timer { id: clipPrimeTimer; interval: 1500; onTriggered: store.clipPrimed = true }
    Timer { id: clipRestart; interval: 10000; onTriggered: clipWatch.running = store.captureClips }

    function addClip(text) {
        if (!text.trim() || text.length > 8000 || ignoredClips[text]) return
        const same = clips.find(c => c.data.text === text)
        if (same) { if (same !== clips[0]) patchRecord(same, {}); return }
        saveRecord("clip", null, { text: text, source: (activeClass || "Omarchy").slice(0, 60), pinned: false })
    }

    // secret: keep it out of this and any other clipboard history.
    function copyText(text, secret) {
        if (secret) ignoredClips[text] = true
        copyProc.environment = { PANEL_COPY: text }
        copyProc.command = ["sh", "-c", "printf '%s' \"$PANEL_COPY\" | wl-copy" + (secret ? " --sensitive" : "")]
        copyProc.running = true
        say("Copied.")
    }
    Process { id: copyProc }

    // Wipes the text on every device. The server drops the content whatever the clocks say.
    function redactClip(clip) {
        put({ id: clip.id, kind: "clip", updatedAt: Math.max(nowMs(), clip.updatedAt + 1), deleted: true, deviceId: deviceId, data: { redacted: true } })
        clearIfCopied.environment = { PANEL_COPY: clip.data.text || "" }
        clearIfCopied.running = true
    }
    Process {
        id: clearIfCopied
        command: ["sh", "-c", "[ \"$(wl-paste -n 2>/dev/null)\" = \"$PANEL_COPY\" ] && wl-copy --clear"]
    }

    function clearClips() {
        const gone = clips.filter(c => !c.data.pinned)
        for (const c of gone) deleteRecord("clip", c.id)
        say(gone.length === 1 ? "Cleared 1 snippet." : "Cleared " + gone.length + " snippets.")
    }

    // ------------------------------------------------------------------ media

    property var remote: null
    property real remoteAnchor: 0
    property real positionMs: 0
    readonly property var player: {
        const list = Mpris.players ? Mpris.players.values : []
        return list.find(p => p.isPlaying && p.trackTitle) || list.find(p => p.trackTitle) || null
    }
    readonly property bool remoteActive: !!remote && remote.deviceId !== deviceId && remote.playback === "playing" && !(player && player.isPlaying)
    readonly property string trackTitle: remoteActive ? (remote.title || "") : player ? player.trackTitle : ""
    readonly property string trackArtist: remoteActive ? (remote.artist || "") : player ? (player.trackArtist || "") : ""
    readonly property string trackAlbum: remoteActive ? (remote.album || "") : player ? (player.trackAlbum || "") : ""
    readonly property real trackMs: remoteActive ? (remote.durationMs || 0)
        : player && player.lengthSupported && player.length > 0 && player.length < 86400 ? player.length * 1000 : 0
    readonly property bool playing: remoteActive || (!!player && player.isPlaying)
    readonly property string trackSource: remoteActive ? "another device" : player ? (player.identity || "") : ""
    readonly property string trackKey: trackTitle + "\n" + trackArtist

    function readPosition() {
        positionMs = remoteActive ? Math.min(trackMs || Infinity, (remote.positionMs || 0) + nowMs() - remoteAnchor)
            : player && player.positionSupported ? player.position * 1000 : 0
    }
    Timer { interval: 250; repeat: true; triggeredOnStart: true; running: store.panelOpen && store.playing; onTriggered: store.readPosition() }

    function seekTo(ms) {
        if (!player || remoteActive || !player.canSeek) return
        player.position = ms / 1000
        positionMs = ms
        relayTimer.restart()
    }

    onTrackKeyChanged: { readPosition(); findLyrics(); relayTimer.restart() }
    onPlayingChanged: { readPosition(); relayTimer.restart() }
    onShareMediaChanged: relayTimer.restart()
    onOnlineLyricsChanged: findLyrics()

    Timer { id: relayTimer; interval: 800; onTriggered: store.relay() }
    Timer { interval: 30000; repeat: true; running: store.shareMedia && !!store.player && store.player.isPlaying; onTriggered: store.relay() }

    property bool relaying: false
    function relay() {
        if (!online) return
        const active = shareMedia && player && player.trackTitle
        if (!active && !relaying) return
        const body = { deviceId: deviceId, playback: !active ? "stopped" : player.isPlaying ? "playing" : "paused" }
        if (active) {
            const cut = s => String(s).slice(0, 170)
            const length = player.lengthSupported && player.length > 0 && player.length < 86400 ? Math.round(player.length * 1000) : 0
            body.title = cut(player.trackTitle)
            if (player.trackArtist) body.artist = cut(player.trackArtist)
            if (player.trackAlbum) body.album = cut(player.trackAlbum)
            if (length) body.durationMs = length
            if (player.positionSupported) body.positionMs = Math.max(0, Math.min(length || 86400000, Math.round(player.position * 1000)))
            if (lyrics.id && lyrics.key === trackKey) body.lyrics = { lrclibId: lyrics.id, instrumental: !!lyrics.instrumental, hasSyncedLyrics: lyrics.lines.length > 0 }
        }
        relaying = !!active
        request("PUT", "/api/media", body, null)
    }

    // Lyrics come from the player's own metadata, or from LRCLIB once the user
    // turns that on: the lookup sends the track's title and artist to lrclib.net.
    property var lyrics: ({ key: "", lines: [] })
    property var lyricsCache: ({})
    readonly property int lyricIndex: lyrics.key === trackKey ? Lrc.indexAt(lyrics.lines, positionMs + 150) : -1

    function setLyrics(found) {
        lyricsCache[found.key] = found
        if (found.key === trackKey) { lyrics = found; if (found.id) relayTimer.restart() }
    }
    function findLyrics() {
        const key = trackKey
        lyrics = { key: key, lines: [] }
        if (!trackTitle) return
        const embedded = !remoteActive && player && player.metadata ? Lrc.parse(player.metadata["xesam:asText"]) : []
        if (embedded.length > 0) { setLyrics({ key: key, lines: embedded }); return }
        if (!onlineLyrics) return
        if (lyricsCache[key]) { lyrics = lyricsCache[key]; return }
        const id = remoteActive && remote.lyrics ? remote.lyrics.lrclibId : null
        if (!id && !trackArtist) return
        let url = "https://lrclib.net/api/get"
        if (id) url += "/" + Number(id)
        else {
            url += "?track_name=" + encodeURIComponent(trackTitle) + "&artist_name=" + encodeURIComponent(trackArtist)
            if (trackAlbum) url += "&album_name=" + encodeURIComponent(trackAlbum)
            if (trackMs) url += "&duration=" + Math.round(trackMs / 1000)
        }
        const xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status === 0) return
            let data = null
            try { data = JSON.parse(xhr.responseText) } catch (e) {}
            setLyrics({
                key: key, id: xhr.status === 200 && data ? Number(data.id) || 0 : 0,
                instrumental: !!(data && data.instrumental), lines: data && data.syncedLyrics ? Lrc.parse(data.syncedLyrics) : []
            })
        }
        xhr.open("GET", url, true)
        xhr.send()
    }

    // ----------------------------------------------------------- this machine

    Timer {
        interval: store.panelOpen ? 3000 : 10000
        repeat: true
        triggeredOnStart: true
        running: store.ready
        onTriggered: hostProc.running = true
    }
    Process {
        id: hostProc
        command: ["sh", "-c",
            "head -1 /proc/stat; awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {if (t>0) print (1-a/t)*100}' /proc/meminfo; " +
            "df --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.split("\n")
                const t = (lines[0] || "").trim().split(/\s+/).slice(1, 9).map(Number)
                const total = t.reduce((a, b) => a + b, 0), idle = (t[3] || 0) + (t[4] || 0)
                const last = store.cpuSample
                store.cpuSample = { total: total, idle: idle }
                store.host = {
                    cpu: last && total > last.total ? (1 - (idle - last.idle) / (total - last.total)) * 100 : store.host.cpu,
                    mem: Number(lines[1]) || 0, disk: Number(lines[2]) || 0
                }
            }
        }
    }

    Timer { interval: 10000; repeat: true; running: store.ready; onTriggered: activeProc.running = true }
    Process {
        id: activeProc
        command: ["sh", "-c",
            "cls=$(hyprctl activewindow -j 2>/dev/null | jq -r '.class // empty'); " +
            "lock=$(loginctl show-session \"$XDG_SESSION_ID\" -p LockedHint --value 2>/dev/null); " +
            "echo \"$lock|$cls\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim(), split = line.indexOf("|")
                const cls = line.slice(split + 1)
                store.activeClass = cls
                if (line.slice(0, split) === "yes" || !cls) return
                const date = Qt.formatDate(new Date(), "yyyy-MM-dd")
                const u = store.usageToday.date === date ? JSON.parse(JSON.stringify(store.usageToday))
                    : { date: date, activeSeconds: 0, apps: {}, games: {}, gameSessions: [] }
                u.activeSeconds += 10
                u.apps[cls] = (u.apps[cls] || 0) + 10
                if (/steam_app|gamescope|wine|lutris/i.test(cls)) u.games[cls] = (u.games[cls] || 0) + 10
                store.usageToday = u
                if (u.activeSeconds % 60 === 0) store.saveRecord("usage_day", "usage-omarchy-" + date + "-" + store.deviceId, u)
            }
        }
    }

    // ---- AI usage files (best effort, same aliases as the Mac app) ----
    Timer { interval: 60000; repeat: true; triggeredOnStart: true; running: store.ready; onTriggered: aiProc.running = true }
    Process {
        id: aiProc
        command: ["sh", "-c",
            "for f in \"$HOME/.codex/usage.json\" \"$HOME/.codex/limits.json\" \"$HOME/.claude/usage.json\" \"$HOME/.claude/limits.json\" \"$HOME/.local/share/opencode/usage.json\" \"$HOME/.local/share/opencode-go/usage.json\"; do " +
            "[ -f \"$f\" ] && { echo \"FILE=$f\"; cat \"$f\"; echo; }; done"]
        stdout: StdioCollector { onStreamFinished: store.readAiUsage(text) }
    }
    function readAiUsage(text) {
        for (const block of text.split("FILE=")) {
            const nl = block.indexOf("\n")
            if (nl === -1) continue
            const path = block.slice(0, nl)
            const provider = path.indexOf(".codex") !== -1 ? "codex" : path.indexOf(".claude") !== -1 ? "claude-code"
                : path.indexOf("opencode-go") !== -1 ? "opencode-go" : "opencode"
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
            const reset = num(obj, ["resetsAt", "resets_at", "reset_at", "reset"])
            if (reset !== null) data.resetsAt = Math.round(reset < 100000000000 ? reset * 1000 : reset)
            const id = "ai-" + provider + "-" + deviceId, old = records[id]
            if (!old || JSON.stringify(old.data) !== JSON.stringify(data)) saveRecord("ai_usage", id, data)
        }
    }
    function num(obj, keys) {
        for (const k of keys) {
            if (typeof obj[k] === "number") return obj[k]
            if (typeof obj[k] === "string" && obj[k] !== "" && !isNaN(Number(obj[k]))) return Number(obj[k])
        }
        return null
    }

    // ---------------------------------------------------------------- updates

    property string updateNote: ""
    readonly property bool updating: updateProc.running
    function checkUpdates() { updateNote = "Checking…"; updateProc.running = true }
    Process {
        id: updateProc
        command: ["sh", "-c", "\"$HOME/.local/bin/panel-update\" 2>&1 | tail -1"]
        stdout: StdioCollector { onStreamFinished: store.updateNote = text.trim().replace(/^panel-update: /, "") || "Updater not installed" }
    }
}
