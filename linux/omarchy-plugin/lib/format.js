.pragma library

// Fixed-width text for values that tick, so the panel never shifts by a digit.

function clock(totalSeconds) {
    const s = Math.max(0, Math.ceil(totalSeconds))
    const h = Math.floor(s / 3600)
    const m = Math.floor((s % 3600) / 60)
    const tail = String(s % 60).padStart(2, "0")
    return h > 0 ? h + ":" + String(m).padStart(2, "0") + ":" + tail : String(m).padStart(2, "0") + ":" + tail
}

function duration(seconds) {
    const m = Math.floor(Math.max(0, seconds) / 60)
    return m < 60 ? m + "m" : Math.floor(m / 60) + "h " + String(m % 60).padStart(2, "0") + "m"
}

function uptime(seconds) {
    return seconds < 86400 ? duration(seconds) : Math.floor(seconds / 86400) + "d " + Math.floor(seconds % 86400 / 3600) + "h"
}

function until(ms) {
    const m = Math.ceil(Math.max(0, ms) / 60000)
    return m < 60 ? m + "m" : Math.floor(m / 60) + "h " + String(m % 60).padStart(2, "0") + "m"
}

function bytes(value) {
    const units = ["B", "KB", "MB", "GB", "TB"]
    let x = Math.max(0, Number(value) || 0), i = 0
    while (x >= 1024 && i < units.length - 1) { x /= 1024; i++ }
    return (i === 0 ? String(Math.round(x)) : x.toFixed(1)) + " " + units[i]
}

function ago(ms, now) {
    const m = Math.floor(Math.max(0, now - ms) / 60000)
    if (m < 1) return "just now"
    if (m < 60) return m + "m ago"
    if (m < 1440) return Math.floor(m / 60) + "h ago"
    return Math.floor(m / 1440) + "d ago"
}

function oneLine(text) {
    return String(text || "").slice(0, 400).replace(/\s+/g, " ").trim()
}

const PRAYERS = { imsak: "Imsak", fajr: "Fajr", sunrise: "Sunrise", dhuhr: "Dhuhr", asr: "Asr", maghrib: "Maghrib", isha: "Isha" }
const FIVE = ["fajr", "dhuhr", "asr", "maghrib", "isha"]

function prayerName(name) { return PRAYERS[name] || String(name) }

// The next of the five daily prayers. The schedule stays usable offline until
// the prayer the server last named has passed.
function nextPrayer(schedule, now) {
    if (!schedule) return null
    for (const t of schedule.times || []) if (FIVE.indexOf(t.name) !== -1 && t.at > now) return t
    const next = schedule.nextPrayer
    return next && next.at > now ? next : null
}

function zonedTime(ms, offsetMinutes) {
    const d = new Date(ms + offsetMinutes * 60000)
    return String(d.getUTCHours()).padStart(2, "0") + ":" + String(d.getUTCMinutes()).padStart(2, "0")
}

function modeLabel(mode) {
    return mode === "short_break" ? "Short break" : mode === "long_break" ? "Long break" : "Focus"
}

function modeSeconds(mode) {
    return mode === "short_break" ? 300 : mode === "long_break" ? 900 : 1500
}
