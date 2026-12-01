package com.vroq.vroq_mobile

import java.io.OutputStream

/**
 * Minimal animated GIF89a writer (no dependencies, plain JVM code so it can
 * be unit-tested off-device).
 *
 * Each frame gets its own 256-colour palette from a median cut over a
 * 15-bit colour histogram, pixels are mapped with Floyd–Steinberg
 * dithering, and the indices are LZW-compressed. The animation loops
 * forever.
 *
 * Usage: GifEncoder(out, w, h).apply { addFrame(argb, delayMs) ...; finish() }
 * where argb holds w*h pixels as 0xAARRGGBB (alpha is ignored).
 */
class GifEncoder(
    private val out: OutputStream,
    private val width: Int,
    private val height: Int,
) {
    init {
        require(width in 1..65535 && height in 1..65535) { "Bad GIF size" }
        writeAscii("GIF89a")
        le16(width)
        le16(height)
        out.write(0x00) // no global colour table
        out.write(0) // background colour index
        out.write(0) // pixel aspect ratio
        // NETSCAPE2.0 application extension: loop forever.
        out.write(0x21)
        out.write(0xFF)
        out.write(11)
        writeAscii("NETSCAPE2.0")
        out.write(3)
        out.write(1)
        le16(0)
        out.write(0)
    }

    private var finished = false
    private val indices = ByteArray(width * height)

    fun addFrame(argb: IntArray, delayMs: Int) {
        check(!finished) { "GIF already finished" }
        require(argb.size >= width * height) { "Frame is too small" }
        val palette = buildPalette(argb)
        mapPixels(argb, palette)

        // Graphic control extension: delay in 1/100 s, no transparency.
        out.write(0x21)
        out.write(0xF9)
        out.write(4)
        out.write(0x04) // disposal: leave in place
        le16(((delayMs + 5) / 10).coerceIn(2, 65535))
        out.write(0)
        out.write(0)

        // Image descriptor with a 256-entry local colour table.
        out.write(0x2C)
        le16(0)
        le16(0)
        le16(width)
        le16(height)
        out.write(0x80 or 0x07)
        for (i in 0 until 256) {
            val c = if (i < palette.size) palette[i] else 0
            out.write((c shr 16) and 0xFF)
            out.write((c shr 8) and 0xFF)
            out.write(c and 0xFF)
        }
        lzw(indices, 8)
    }

    fun finish() {
        if (finished) return
        finished = true
        out.write(0x3B)
        out.flush()
    }

    // ------------------------------------------------------------ palette

    /** Sums of the real 8-bit channels per 15-bit histogram key. */
    private val sumR = LongArray(32768)
    private val sumG = LongArray(32768)
    private val sumB = LongArray(32768)

    private inner class Box(val colors: IntArray, val counts: IntArray, val from: Int, val to: Int) {
        // Ranges of the 5-bit channels inside this box.
        var rMin = 31; var rMax = 0
        var gMin = 31; var gMax = 0
        var bMin = 31; var bMax = 0
        var total = 0L

        init {
            for (i in from until to) {
                val c = colors[i]
                val r = c shr 10 and 31
                val g = c shr 5 and 31
                val b = c and 31
                if (r < rMin) rMin = r
                if (r > rMax) rMax = r
                if (g < gMin) gMin = g
                if (g > gMax) gMax = g
                if (b < bMin) bMin = b
                if (b > bMax) bMax = b
                total += counts[i]
            }
        }

        val size get() = to - from
        val spread get() = maxOf(rMax - rMin, gMax - gMin, bMax - bMin)

        /** Mean of the real pixel colours in this box, as 0xRRGGBB. */
        fun average(): Int {
            var r = 0L; var g = 0L; var b = 0L; var n = 0L
            for (i in from until to) {
                val k = colors[i]
                r += sumR[k]
                g += sumG[k]
                b += sumB[k]
                n += counts[i]
            }
            if (n == 0L) return 0
            fun avg(v: Long) = ((v + n / 2) / n).toInt().coerceIn(0, 255)
            return (avg(r) shl 16) or (avg(g) shl 8) or avg(b)
        }
    }

    /** Up to 256 colours (0xRRGGBB) chosen by median cut. */
    private fun buildPalette(argb: IntArray): IntArray {
        val hist = IntArray(32768)
        sumR.fill(0)
        sumG.fill(0)
        sumB.fill(0)
        for (i in 0 until width * height) {
            val p = argb[i]
            val k = key(p)
            hist[k]++
            sumR[k] += (p shr 16 and 0xFF).toLong()
            sumG[k] += (p shr 8 and 0xFF).toLong()
            sumB[k] += (p and 0xFF).toLong()
        }
        var used = 0
        for (h in hist) if (h > 0) used++
        val colors = IntArray(used)
        val counts = IntArray(used)
        var j = 0
        for (k in hist.indices) {
            if (hist[k] > 0) {
                colors[j] = k
                counts[j] = hist[k]
                j++
            }
        }
        val boxes = ArrayList<Box>()
        boxes.add(Box(colors, counts, 0, used))
        while (boxes.size < 256) {
            // Split the box with the widest channel range that can be split.
            var best = -1
            var bestScore = -1L
            for (i in boxes.indices) {
                val b = boxes[i]
                if (b.size < 2) continue
                val score = b.spread.toLong() * 1_000_000L + minOf(b.total, 999_999L)
                if (score > bestScore) {
                    bestScore = score
                    best = i
                }
            }
            if (best < 0) break
            val box = boxes.removeAt(best)
            val shift = when (box.spread) {
                box.rMax - box.rMin -> 10
                box.gMax - box.gMin -> 5
                else -> 0
            }
            sortRange(colors, counts, box.from, box.to, shift)
            // Median by pixel count, never an empty half.
            val half = box.total / 2
            var acc = 0L
            var mid = box.from + 1
            for (i in box.from until box.to - 1) {
                acc += counts[i]
                mid = i + 1
                if (acc >= half) break
            }
            boxes.add(Box(colors, counts, box.from, mid))
            boxes.add(Box(colors, counts, mid, box.to))
        }
        return IntArray(boxes.size) { boxes[it].average() }
    }

    /** Sorts colours[from, to) (and their counts) by one 5-bit channel. */
    private fun sortRange(colors: IntArray, counts: IntArray, from: Int, to: Int, shift: Int) {
        val n = to - from
        val packed = LongArray(n) { i ->
            val c = colors[from + i]
            ((c shr shift and 31).toLong() shl 48) or (c.toLong() shl 24) or counts[from + i].toLong()
        }
        packed.sort()
        for (i in 0 until n) {
            colors[from + i] = ((packed[i] shr 24) and 0x7FFF).toInt()
            counts[from + i] = (packed[i] and 0xFFFFFF).toInt()
        }
    }

    // ------------------------------------------------------------ mapping

    private fun mapPixels(argb: IntArray, palette: IntArray) {
        val lut = IntArray(32768) { -1 }
        fun nearest(k: Int): Int {
            val cached = lut[k]
            if (cached >= 0) return cached
            val r = (k shr 10 and 31) * 255 / 31
            val g = (k shr 5 and 31) * 255 / 31
            val b = (k and 31) * 255 / 31
            var best = 0
            var bestD = Int.MAX_VALUE
            for (i in palette.indices) {
                val c = palette[i]
                val dr = (c shr 16 and 0xFF) - r
                val dg = (c shr 8 and 0xFF) - g
                val db = (c and 0xFF) - b
                val d = 3 * dr * dr + 4 * dg * dg + 2 * db * db
                if (d < bestD) {
                    bestD = d
                    best = i
                    if (d == 0) break
                }
            }
            lut[k] = best
            return best
        }

        // Floyd–Steinberg with two rows of error (r, g, b per pixel).
        var cur = IntArray((width + 2) * 3)
        var next = IntArray((width + 2) * 3)
        for (y in 0 until height) {
            next.fill(0)
            for (x in 0 until width) {
                val p = argb[y * width + x]
                val e = (x + 1) * 3
                val r = ((p shr 16 and 0xFF) + cur[e] / 16).coerceIn(0, 255)
                val g = ((p shr 8 and 0xFF) + cur[e + 1] / 16).coerceIn(0, 255)
                val b = ((p and 0xFF) + cur[e + 2] / 16).coerceIn(0, 255)
                val idx = nearest(((r shr 3) shl 10) or ((g shr 3) shl 5) or (b shr 3))
                indices[y * width + x] = idx.toByte()
                val c = palette[idx]
                val er = r - (c shr 16 and 0xFF)
                val eg = g - (c shr 8 and 0xFF)
                val eb = b - (c and 0xFF)
                // 7/16 right, 3/16 down-left, 5/16 down, 1/16 down-right.
                cur[e + 3] += er * 7; cur[e + 4] += eg * 7; cur[e + 5] += eb * 7
                next[e - 3] += er * 3; next[e - 2] += eg * 3; next[e - 1] += eb * 3
                next[e] += er * 5; next[e + 1] += eg * 5; next[e + 2] += eb * 5
                next[e + 3] += er; next[e + 4] += eg; next[e + 5] += eb
            }
            val t = cur
            cur = next
            next = t
        }
    }

    // ------------------------------------------------------------ LZW

    private val block = ByteArray(255)
    private var blockLen = 0
    private var bitBuf = 0
    private var bitCount = 0

    private fun lzw(data: ByteArray, minCodeSize: Int) {
        out.write(minCodeSize)
        val clear = 1 shl minCodeSize
        val eoi = clear + 1
        var codeSize = minCodeSize + 1
        var next = clear + 2
        // Key: prefix code (12 bits) << 8 | next index.
        val dict = HashMap<Int, Int>(8192)
        blockLen = 0
        bitBuf = 0
        bitCount = 0

        emit(clear, codeSize)
        if (data.isEmpty()) {
            emit(eoi, codeSize)
            flushBits()
            return
        }
        var prefix = data[0].toInt() and 0xFF
        for (i in 1 until data.size) {
            val k = data[i].toInt() and 0xFF
            val key = (prefix shl 8) or k
            val code = dict[key]
            if (code != null) {
                prefix = code
                continue
            }
            emit(prefix, codeSize)
            if (next < 4096) {
                dict[key] = next
                // The decoder widens codes once the next free code no
                // longer fits; it lags one entry behind the encoder.
                if (next == (1 shl codeSize) && codeSize < 12) codeSize++
                next++
            } else {
                emit(clear, codeSize)
                dict.clear()
                codeSize = minCodeSize + 1
                next = clear + 2
            }
            prefix = k
        }
        emit(prefix, codeSize)
        emit(eoi, codeSize)
        flushBits()
    }

    private fun emit(code: Int, size: Int) {
        bitBuf = bitBuf or (code shl bitCount)
        bitCount += size
        while (bitCount >= 8) {
            pushByte(bitBuf and 0xFF)
            bitBuf = bitBuf ushr 8
            bitCount -= 8
        }
    }

    private fun flushBits() {
        if (bitCount > 0) pushByte(bitBuf and 0xFF)
        bitBuf = 0
        bitCount = 0
        if (blockLen > 0) {
            out.write(blockLen)
            out.write(block, 0, blockLen)
            blockLen = 0
        }
        out.write(0) // block terminator
    }

    private fun pushByte(b: Int) {
        block[blockLen++] = b.toByte()
        if (blockLen == 255) {
            out.write(255)
            out.write(block, 0, 255)
            blockLen = 0
        }
    }

    // ------------------------------------------------------------ helpers

    private fun key(p: Int): Int =
        ((p shr 19 and 31) shl 10) or ((p shr 11 and 31) shl 5) or (p shr 3 and 31)

    private fun le16(v: Int) {
        out.write(v and 0xFF)
        out.write(v shr 8 and 0xFF)
    }

    private fun writeAscii(s: String) = out.write(s.toByteArray(Charsets.US_ASCII))
}
