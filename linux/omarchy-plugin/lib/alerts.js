.pragma library

// Muted alerts and watched services, in the words the panel uses for them.

const RULES = {
    "conn-burst": "Connection alerts", "req-spike": "Request alerts", "ssh-fail-burst": "SSH login alerts",
    "high-cpu": "CPU alerts", "disk-full": "Disk alerts", "ai-plan-near-limit": "AI plan alerts",
    "active-hours-target": "Active hours alerts"
}

function serviceName(unit) { return String(unit).replace(/\.service$/, "") }

function ruleLabel(rule) {
    if (rule === "all") return "Alerts"
    if (RULES[rule]) return RULES[rule]
    return serviceName(String(rule).replace(/^systemd:/, "")) + " alerts"
}

// Only alerts the server raises itself can be muted. Notices posted by hand or
// by a script keep arriving, whatever rule name they carry.
function canMute(rule) { return !!rule && (RULES[rule] !== undefined || String(rule).startsWith("systemd:")) }

function active(snoozes, now) {
    return (snoozes || []).filter(s => s.until > now)
        .sort((a, b) => (b.rule === "all") - (a.rule === "all") || (a.rule < b.rule ? -1 : 1))
}

function isMuted(snoozes, rule, now) {
    return canMute(rule) && (snoozes || []).some(s => s.until > now && (s.rule === "all" || s.rule === rule))
}

// One Mute button per rule, on its newest notice: rule -> notice id.
function muteOffers(notices, snoozes, now) {
    const offers = {}
    for (const n of notices)
        if (n.level !== "info" && canMute(n.rule) && !offers[n.rule] && !isMuted(snoozes, n.rule, now)) offers[n.rule] = n.id
    return offers
}

// Services that are down first, then in the server's own order.
function services(list) {
    const rows = (list || []).map(s => {
        const down = s.state === "failed" || s.state === "inactive"
        return {
            unit: s.name, name: serviceName(s.name), down: down,
            word: down ? "Service down" : s.state === "active" ? "Running" : "Could not check",
            detail: s.state === "failed" ? "failed" : s.state === "inactive" ? "stopped" : ""
        }
    })
    return rows.filter(r => r.down).concat(rows.filter(r => !r.down))
}

function downLabel(rows) {
    const down = rows.filter(r => r.down)
    return down.length === 0 ? "" : down.length === 1 ? "Service down: " + down[0].name : down.length + " services down"
}
