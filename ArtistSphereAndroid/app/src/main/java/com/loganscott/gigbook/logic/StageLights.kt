package com.loganscott.gigbook.logic

/**
 * Stage-light artwork: what shows wherever a profile has no photo (avatars, covers, list
 * thumbnails), from the redesign (branding/redesign/board.png). Two or three soft coloured lights
 * on near-black, placed by a hash of the name, so each profile always gets the same art. The iPhone
 * (Logic/StageLights.swift) and web (src/logic/stage.ts) use the same recipe and must give identical
 * lights for the same name (StageLightsTest).
 */
data class StageLight(
    /** Centre, 0 to 1 across and down. */
    val x: Double, val y: Double,
    /** Radius as a share of the artwork's longer side. */
    val radius: Double,
    /** 0xRRGGBB */
    val color: Long,
    val opacity: Double,
)

object StageLights {
    /** The near-black the lights glow on. */
    const val BACKGROUND = 0x070306L
    private val PINKS = longArrayOf(0xFF2E93L, 0xFF6FB5L, 0xFF1FD2L)
    private const val CYAN = 0x00E5FFL

    fun lights(seed: String): List<StageLight> {
        // FNV-1a over the name's UTF-8 bytes, then xorshift32 for the numbers (Ints wrap like UInt32).
        var h = 2166136261L.toInt()
        for (b in seed.trim().lowercase().toByteArray(Charsets.UTF_8)) {
            h = h xor (b.toInt() and 0xFF)
            h *= 16777619
        }
        if (h == 0) h = 1
        fun next(): Double {
            h = h xor (h shl 13)
            h = h xor (h ushr 17)
            h = h xor (h shl 5)
            return (h.toLong() and 0xFFFFFFFFL).toDouble() / 4294967296.0
        }
        fun pink() = PINKS[(next() * 3).toInt() % 3]
        val out = mutableListOf<StageLight>()
        run {
            val x = 0.15 + 0.3 * next(); val y = 0.05 + 0.35 * next(); val r = 0.55 + 0.25 * next(); val c = pink()
            out += StageLight(x, y, r, c, 0.9)
        }
        run {
            val x = 0.55 + 0.3 * next(); val y = 0.15 + 0.4 * next(); val r = 0.45 + 0.25 * next(); val c = pink()
            out += StageLight(x, y, r, c, 0.7)
        }
        if (next() < 0.5) {
            val x = 0.3 + 0.4 * next(); val y = 0.75 + 0.2 * next(); val r = 0.35 + 0.2 * next()
            out += StageLight(x, y, r, CYAN, 0.55)
        }
        return out
    }
}
