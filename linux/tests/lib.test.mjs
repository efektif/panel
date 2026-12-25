// node --test linux/tests/
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import test from "node:test"
import vm from "node:vm"

function load(name, exported) {
    const source = readFileSync(new URL(`../omarchy-plugin/lib/${name}.js`, import.meta.url), "utf8")
    return vm.runInNewContext(source.replace(".pragma library", "") + `;({ ${exported} })`)
}
const plain = value => JSON.parse(JSON.stringify(value))

const F = load("format", "clock, duration, until, bytes, ago, oneLine, nextPrayer, zonedTime")
const L = load("lrc", "parse, indexAt")
const C = load("cities", "search, ALL")
const Q = load("qr", "encode")

test("clocks keep their width", () => {
    assert.equal(F.clock(0), "00:00")
    assert.equal(F.clock(65.2), "01:06")
    assert.equal(F.clock(3661), "1:01:01")
    assert.equal(F.until(61 * 60000), "1h 01m")
    assert.equal(F.bytes(1536), "1.5 KB")
})

test("next prayer skips imsak and sunrise and survives going offline", () => {
    const s = JSON.parse(readFileSync(new URL("../../protocol/fixtures/workspace.json", import.meta.url))).prayer
    assert.equal(F.nextPrayer(s, s.serverNow).name, "dhuhr")
    assert.equal(F.nextPrayer(s, s.times[0].at - 1).name, "fajr")
    const isha = s.times.at(-1).at
    assert.equal(F.nextPrayer(s, isha + 1), null)
    const tomorrow = { name: "fajr", at: isha + 1000 }
    assert.equal(F.nextPrayer({ ...s, nextPrayer: tomorrow }, isha + 1).at, tomorrow.at)
    assert.equal(F.nextPrayer(null, 0), null)
})

test("synced lyrics", () => {
    const lines = L.parse("[ar:x]\n[00:01.50]one\n[00:10.00][00:03.05]two\nplain")
    assert.deepEqual(plain(lines), [{ at: 1500, text: "one" }, { at: 3050, text: "two" }, { at: 10000, text: "two" }])
    assert.equal(L.indexAt(lines, 0), -1)
    assert.equal(L.indexAt(lines, 3050), 1)
    assert.equal(L.indexAt(lines, 99999), 2)
    assert.equal(L.parse("no stamps").length, 0)
})

test("city search", () => {
    assert.equal(C.search("jak", "UTC")[0].city, "Jakarta")
    assert.equal(C.search("ban", "UTC")[0].city, "Bandung")
    assert.equal(C.search("-6.2, 106.8", "Asia/Jakarta")[0].longitude, 106.8)
    assert.equal(C.search("99, 0", "UTC").length, 0)
    for (const c of C.ALL) assert.doesNotThrow(() => new Intl.DateTimeFormat("en", { timeZone: c.timezone }), c.city)
})

test("QR size grows with the text and refuses what will not fit", () => {
    assert.equal(Q.encode("a").length, 21)
    assert.equal(Q.encode("https://panel.example/drop/" + "0".repeat(64)).length, 41)
    assert.equal(Q.encode("x".repeat(667)), null)
})

const K = load("capture", "parse, request, settle")
const A = load("alerts", "ruleLabel, canMute, active, isMuted, muteOffers, services, downLabel")

test("a captured line becomes a task or a note", () => {
    assert.equal(K.parse("task", "  "), null)
    assert.deepEqual(plain(K.parse("task", " Pay rent! ")), { title: "Pay rent", done: false, due: null, priority: "high", pinned: false })
    assert.equal(K.parse("task", "!").title, "!")
    assert.deepEqual(plain(K.parse("note", "Look!")), { title: "Look!", body: "", pinned: false })
    const rec = { id: "task-1", kind: "task", data: K.parse("task", "Call") }
    assert.deepEqual(plain(K.request(rec)), { id: "task-1", kind: "task", title: "Call", pinned: false })
})

test("a capture reply never loses what was changed here meanwhile", () => {
    const local = { id: "t", kind: "task", updatedAt: 100, deleted: false, deviceId: "me", data: K.parse("task", "Call"), _dirty: true, _capture: 100 }
    const reply = { id: "t", kind: "task", updatedAt: 900, deleted: false, deviceId: "panel-server", data: { title: "Call", done: false, pinned: false } }
    assert.deepEqual(plain(K.settle(local, 100, reply, "me")), { record: reply, dirty: false })
    // Completed while the request was on its way, on a clock behind the server's.
    const done = { ...local, updatedAt: 150, data: { ...local.data, done: true } }
    const kept = K.settle(done, 100, reply, "me")
    assert.deepEqual([kept.dirty, kept.record.updatedAt, kept.record.data.done, "_capture" in kept.record], [true, 901, true, false])
    const gone = K.settle({ ...local, updatedAt: 150, deleted: true, data: {} }, 100, reply, "me")
    assert.deepEqual([gone.dirty, gone.record.deleted, gone.record.updatedAt], [true, true, 901])
    // The capture route has no priority, so that follows on top of whatever the server holds.
    const high = K.settle({ ...local, data: K.parse("task", "Call!") }, 100, { ...reply, data: { ...reply.data, title: "Call Ana" } }, "me")
    assert.deepEqual([high.dirty, high.record.data.title, high.record.data.priority, high.record.deviceId], [true, "Call Ana", "high", "me"])
    // A retry that finds the item deleted elsewhere accepts that.
    assert.equal(K.settle({ ...local, data: K.parse("task", "Call!") }, 100, { ...reply, deleted: true, data: {} }, "me").dirty, false)
})

test("mutes cover generated alerts until their deadline", () => {
    const all = [{ rule: "all", until: 2000 }], ssh = [{ rule: "ssh-fail-burst", until: 2000 }]
    assert.equal(A.isMuted(all, "high-cpu", 1999), true)
    assert.equal(A.isMuted(all, "high-cpu", 2000), false)
    assert.equal(A.isMuted(ssh, "high-cpu", 0), false)
    assert.equal(A.isMuted(all, "systemd:caddy.service", 0), true)
    // Posted by hand or by a script: these keep arriving.
    assert.equal(A.isMuted(all, null, 0), false)
    assert.equal(A.isMuted(all, "fail2ban", 0), false)
    assert.equal(A.isMuted(undefined, "high-cpu", 0), false)
    assert.deepEqual(plain(A.active([ssh[0], { rule: "disk-full", until: 5 }, all[0]], 10)).map(s => s.rule), ["all", "ssh-fail-burst"])
    assert.equal(A.ruleLabel("systemd:caddy.service"), "caddy alerts")
    const notices = [{ id: "3", level: "warn", rule: "high-cpu" }, { id: "2", level: "warn", rule: "high-cpu" }, { id: "1", level: "alert", rule: "ssh-fail-burst" }, { id: "0", level: "alert", rule: null }]
    assert.deepEqual(plain(A.muteOffers(notices, ssh, 0)), { "high-cpu": "3" })
})

test("services that are down come first and are named", () => {
    const rows = A.services([
        { name: "caddy.service", state: "active" }, { name: "db.service", state: "failed" },
        { name: "x.timer", state: "unknown" }, { name: "w.service", state: "inactive" }
    ])
    assert.deepEqual(plain(rows).map(r => [r.name, r.word, r.detail]), [
        ["db", "Service down", "failed"], ["w", "Service down", "stopped"], ["caddy", "Running", ""], ["x.timer", "Could not check", ""]])
    assert.equal(A.downLabel(rows), "2 services down")
    assert.equal(A.downLabel(rows.slice(1)), "Service down: w")
    assert.equal(A.services(undefined).length, 0)
})
