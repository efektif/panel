.pragma library

// QR Code encoder: byte mode, error correction level M, versions 1–20 (up to
// 666 bytes). Drop links are secrets, so the code is drawn here rather than by
// a helper that would see the link in its arguments.

const ECC_PER_BLOCK = [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26]
const BLOCKS = [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16]
const MAX_VERSION = 20

function rawModules(v) {
    let n = (16 * v + 128) * v + 64
    if (v >= 2) {
        const align = Math.floor(v / 7) + 2
        n -= (25 * align - 10) * align - 55
        if (v >= 7) n -= 36
    }
    return n
}

function dataCodewords(v) { return Math.floor(rawModules(v) / 8) - ECC_PER_BLOCK[v] * BLOCKS[v] }

function utf8(text) {
    const s = unescape(encodeURIComponent(text)), out = []
    for (let i = 0; i < s.length; i++) out.push(s.charCodeAt(i))
    return out
}

function gfMul(x, y) {
    let z = 0
    for (let i = 7; i >= 0; i--) {
        z = (z << 1) ^ ((z >>> 7) * 0x11d)
        z ^= ((y >>> i) & 1) * x
    }
    return z
}

function divisor(degree) {
    const out = new Array(degree).fill(0)
    out[degree - 1] = 1
    let root = 1
    for (let i = 0; i < degree; i++) {
        for (let j = 0; j < degree; j++) {
            out[j] = gfMul(out[j], root)
            if (j + 1 < degree) out[j] ^= out[j + 1]
        }
        root = gfMul(root, 2)
    }
    return out
}

function remainder(data, div) {
    const out = div.map(() => 0)
    for (const b of data) {
        const factor = b ^ out.shift()
        out.push(0)
        for (let i = 0; i < div.length; i++) out[i] ^= gfMul(div[i], factor)
    }
    return out
}

function codewords(bytes, v) {
    const bits = []
    const put = (value, len) => { for (let i = len - 1; i >= 0; i--) bits.push((value >>> i) & 1) }
    put(4, 4)
    put(bytes.length, v < 10 ? 8 : 16)
    for (const b of bytes) put(b, 8)
    const capacity = dataCodewords(v) * 8
    put(0, Math.min(4, capacity - bits.length))
    put(0, (8 - bits.length % 8) % 8)
    for (let pad = 0xec; bits.length < capacity; pad ^= 0xec ^ 0x11) put(pad, 8)
    const data = []
    for (let i = 0; i < bits.length; i += 8) {
        let b = 0
        for (let j = 0; j < 8; j++) b = (b << 1) | bits[i + j]
        data.push(b)
    }

    const count = BLOCKS[v], ecc = ECC_PER_BLOCK[v], raw = Math.floor(rawModules(v) / 8)
    const shortBlocks = count - raw % count, shortLen = Math.floor(raw / count)
    const div = divisor(ecc), blocks = []
    for (let i = 0, k = 0; i < count; i++) {
        const chunk = data.slice(k, k + shortLen - ecc + (i < shortBlocks ? 0 : 1))
        k += chunk.length
        const check = remainder(chunk, div)
        if (i < shortBlocks) chunk.push(null)
        blocks.push(chunk.concat(check))
    }
    const out = []
    for (let i = 0; i < blocks[0].length; i++)
        for (const block of blocks) if (block[i] !== null) out.push(block[i])
    return out
}

function alignments(v) {
    if (v === 1) return []
    const n = Math.floor(v / 7) + 2
    const step = Math.floor((v * 8 + n * 3 + 5) / (n * 4 - 4)) * 2
    const out = [6]
    for (let pos = v * 4 + 10; out.length < n; pos -= step) out.splice(1, 0, pos)
    return out
}

const MASKS = [
    (x, y) => (x + y) % 2 === 0, (x, y) => y % 2 === 0, (x, y) => x % 3 === 0, (x, y) => (x + y) % 3 === 0,
    (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0, (x, y) => x * y % 2 + x * y % 3 === 0,
    (x, y) => (x * y % 2 + x * y % 3) % 2 === 0, (x, y) => ((x + y) % 2 + x * y % 3) % 2 === 0
]

function drawFormat(grid, fixed, size, mask) {
    let rem = mask // level M is 0b00
    for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537)
    const bits = (mask << 10 | rem) ^ 0x5412
    const set = (x, y, i) => { grid[y][x] = ((bits >>> i) & 1) === 1; fixed[y][x] = true }
    for (let i = 0; i <= 5; i++) set(8, i, i)
    set(8, 7, 6); set(8, 8, 7); set(7, 8, 8)
    for (let i = 9; i < 15; i++) set(14 - i, 8, i)
    for (let i = 0; i < 8; i++) set(size - 1 - i, 8, i)
    for (let i = 8; i < 15; i++) set(8, size - 15 + i, i)
    grid[size - 8][8] = true
    fixed[size - 8][8] = true
}

function penalty(grid, size) {
    let score = 0, dark = 0
    const finder = /(?=(?:00001011101|10111010000))/g
    for (let axis = 0; axis < 2; axis++) {
        for (let i = 0; i < size; i++) {
            let line = "", run = 0, last = null
            for (let j = 0; j < size; j++) {
                const on = axis ? grid[j][i] : grid[i][j]
                line += on ? "1" : "0"
                if (on === last) { run++; if (run === 5) score += 3; else if (run > 5) score++ } else { last = on; run = 1 }
                if (!axis && on) dark++
            }
            score += 40 * (line.match(finder) || []).length
        }
    }
    for (let y = 0; y < size - 1; y++)
        for (let x = 0; x < size - 1; x++)
            if (grid[y][x] === grid[y][x + 1] && grid[y][x] === grid[y + 1][x] && grid[y][x] === grid[y + 1][x + 1]) score += 3
    return score + 10 * Math.floor(Math.abs(dark * 20 - size * size * 10) / (size * size))
}

// Rows of booleans, true for a dark module; null when the text is too long.
function encode(text) {
    const bytes = utf8(String(text))
    let v = 1
    while (v <= MAX_VERSION && 4 + (v < 10 ? 8 : 16) + bytes.length * 8 > dataCodewords(v) * 8) v++
    if (v > MAX_VERSION) return null

    const size = v * 4 + 17
    const grid = [], fixed = []
    for (let y = 0; y < size; y++) { grid.push(new Array(size).fill(false)); fixed.push(new Array(size).fill(false)) }
    const set = (x, y, on) => { if (x >= 0 && y >= 0 && x < size && y < size) { grid[y][x] = on; fixed[y][x] = true } }

    for (let i = 0; i < size; i++) { set(6, i, i % 2 === 0); set(i, 6, i % 2 === 0) }
    for (const c of [[3, 3], [size - 4, 3], [3, size - 4]])
        for (let dy = -4; dy <= 4; dy++)
            for (let dx = -4; dx <= 4; dx++) {
                const d = Math.max(Math.abs(dx), Math.abs(dy))
                set(c[0] + dx, c[1] + dy, d !== 2 && d !== 4)
            }
    const align = alignments(v), last = align.length - 1
    for (let i = 0; i <= last; i++)
        for (let j = 0; j <= last; j++) {
            if ((i === 0 && j === 0) || (i === 0 && j === last) || (i === last && j === 0)) continue
            for (let dy = -2; dy <= 2; dy++)
                for (let dx = -2; dx <= 2; dx++) set(align[i] + dx, align[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
        }
    if (v >= 7) {
        let rem = v
        for (let i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25)
        const bits = v << 12 | rem
        for (let i = 0; i < 18; i++) {
            const on = ((bits >>> i) & 1) === 1, a = size - 11 + i % 3, b = Math.floor(i / 3)
            set(a, b, on)
            set(b, a, on)
        }
    }
    drawFormat(grid, fixed, size, 0)

    const words = codewords(bytes, v)
    let i = 0
    for (let right = size - 1; right >= 1; right -= 2) {
        if (right === 6) right = 5
        for (let vert = 0; vert < size; vert++)
            for (let j = 0; j < 2; j++) {
                const x = right - j, y = ((right + 1) & 2) === 0 ? size - 1 - vert : vert
                if (!fixed[y][x] && i < words.length * 8) {
                    grid[y][x] = ((words[i >>> 3] >>> (7 - (i & 7))) & 1) === 1
                    i++
                }
            }
    }

    let best = null, bestScore = Infinity
    for (let m = 0; m < 8; m++) {
        const masked = grid.map((row, y) => row.map((on, x) => fixed[y][x] ? on : on !== MASKS[m](x, y)))
        drawFormat(masked, fixed, size, m)
        const score = penalty(masked, size)
        if (score < bestScore) { bestScore = score; best = masked }
    }
    return best
}
