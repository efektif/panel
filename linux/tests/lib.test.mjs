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
