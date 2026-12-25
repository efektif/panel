.pragma library

// Quick capture. The item is kept on this machine first, under an ID that every
// retry reuses, and handed to POST /v1/capture once the server answers.
// `_capture` on a record is the time it was captured, until that has happened.

// What one typed line becomes, or null when there is nothing to save.
function parse(kind, text) {
    let title = String(text || "").trim()
    if (!title) return null
    if (kind === "note") return { title: title, body: "", pinned: false }
    const high = title.length > 1 && title.endsWith("!")
    if (high) title = title.slice(0, -1).trim()
    return { title: title, done: false, due: null, priority: high ? "high" : "normal", pinned: false }
}

function request(rec) {
    const body = { id: rec.id, kind: rec.kind, title: rec.data.title || "", pinned: !!rec.data.pinned }
    if (rec.data.body) body.body = rec.data.body
    return body
}

// The server stamps a captured item with its own clock. Whatever was changed
// here since, and whatever the capture route does not carry, must still win
// over that stamp and go out with the next sync.
function settle(local, capturedAt, reply, deviceId) {
    const server = Object.assign({}, reply)
    if (!local) return { record: server, dirty: false }
    if (local.updatedAt !== capturedAt) {
        return { record: {
            id: local.id, kind: local.kind, updatedAt: Math.max(local.updatedAt, reply.updatedAt + 1),
            deleted: !!local.deleted, deviceId: local.deviceId, data: local.data
        }, dirty: true }
    }
    if (!reply.deleted && local.data.priority === "high" && !reply.data.priority) {
        server.data = Object.assign({}, reply.data, { priority: "high" })
        server.updatedAt = reply.updatedAt + 1
        server.deviceId = deviceId
        return { record: server, dirty: true }
    }
    return { record: server, dirty: false }
}
