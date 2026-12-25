.pragma library

// "[mm:ss.xx] words" → [{ at: ms, text }], sorted. Untimed text gives [].
function parse(raw) {
    const out = []
    for (const line of String(raw || "").slice(0, 200000).split("\n")) {
        const stamps = line.match(/\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]/g)
        if (!stamps) continue
        const text = line.replace(/\[[^\]]*\]/g, "").trim()
        for (const stamp of stamps) {
            const p = /\[(\d+):(\d+)(?:[.:](\d+))?\]/.exec(stamp)
            const fraction = p[3] ? Number("0." + p[3]) * 1000 : 0
            out.push({ at: Number(p[1]) * 60000 + Number(p[2]) * 1000 + Math.round(fraction), text: text })
        }
    }
    return out.sort((a, b) => a.at - b.at)
}

function indexAt(lines, positionMs) {
    let lo = 0, hi = lines.length - 1, found = -1
    while (lo <= hi) {
        const mid = (lo + hi) >> 1
        if (lines[mid].at <= positionMs) { found = mid; lo = mid + 1 } else hi = mid - 1
    }
    return found
}
