package fol.royale

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.RectF
import android.graphics.Shader
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.sin

/**
 * The ground of the arena, painted once into a bitmap (grass, trodden path, river banks, bridges, paving
 * under the towers) plus the moving ripples of the river, which are drawn on top every frame.
 */
class Arena(private val ink: Ink) {
    private var rivers = IntArray(0)
    private val tmp = RectF()

    private val water = 0xFF3C8FD9.toInt()
    private val waterD = 0xFF2F78C0.toInt()
    private val sand = 0xFFE0D1A0.toInt()
    private val dirtA = 0xFFD2BD7B.toInt()
    private val dirtB = 0xFFC9B370.toInt()

    fun build(tile: Float): Bitmap {
        val bw = max(1, (18 * tile).toInt())
        val bh = max(1, (32 * tile).toInt())
        val bmp = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val rnd = java.util.Random(7)
        val list = ArrayList<Int>()
        for (r in 0 until 32) for (col in 0 until 18) {
            val l = col * tile
            val t = r * tile
            when (Native.cell(r, col)) {
                2 -> {
                    drawWater(c, l, t, tile, r, col)
                    list.add(r * 18 + col)
                }
                4 -> drawBridge(c, l, t, tile, r, col)
                3 -> {
                    ink.fill.shader = null
                    ink.fill.color = 0xFF2B2A27.toInt()
                    c.drawRect(l, t, l + tile + 1f, t + tile + 1f, ink.fill)
                }
                1 -> drawPaving(c, l, t, tile, col, r, rnd)
                else -> {
                    if ((col == 3 || col == 14) && r in 8..23) drawPath(c, l, t, tile, col, r, rnd)
                    else ink.grassCell(c, l, t, tile, col, r, rnd)
                }
            }
        }
        rivers = list.toIntArray()
        // the sides sink a little, so the lawn does not end in a hard line at the edge of the screen
        val edge = tile * 0.5f
        ink.fill.shader = LinearGradient(0f, 0f, edge, 0f, 0x55000000, 0x00000000, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, edge, bh.toFloat(), ink.fill)
        ink.fill.shader = LinearGradient(bw - edge, 0f, bw.toFloat(), 0f, 0x00000000, 0x55000000, Shader.TileMode.CLAMP)
        c.drawRect(bw - edge, 0f, bw.toFloat(), bh.toFloat(), ink.fill)
        ink.fill.shader = null
        return bmp
    }

    private fun isLand(v: Int) = v == 0 || v == 1

    private fun drawWater(c: Canvas, l: Float, t: Float, tile: Float, r: Int, col: Int) {
        ink.fill.shader = ink.vgrad(t, t + tile, water, waterD)
        c.drawRect(l, t, l + tile + 1f, t + tile + 1f, ink.fill)
        ink.fill.shader = null
        val bank = tile * 0.16f
        if (isLand(Native.cell(r - 1, col))) {
            ink.fill.color = sand
            c.drawRect(l, t, l + tile + 1f, t + bank, ink.fill)
            ink.fill.color = 0x99FFFFFF.toInt()
            c.drawRect(l, t + bank, l + tile + 1f, t + bank + max(1f, tile * 0.05f), ink.fill)
        }
        if (isLand(Native.cell(r + 1, col))) {
            ink.fill.color = sand
            c.drawRect(l, t + tile - bank, l + tile + 1f, t + tile + 1f, ink.fill)
            ink.fill.color = 0x99FFFFFF.toInt()
            c.drawRect(l, t + tile - bank - max(1f, tile * 0.05f), l + tile + 1f, t + tile - bank, ink.fill)
        }
    }

    private fun drawBridge(c: Canvas, l: Float, t: Float, tile: Float, r: Int, col: Int) {
        // shadow on the water on both sides
        ink.fill.color = 0x33000000
        c.drawRect(l - tile * 0.05f, t, l + tile + tile * 0.05f + 1f, t + tile + 1f, ink.fill)
        val plank = tile / 4f
        for (k in 0 until 4) {
            ink.fill.color = if ((k + r) % 2 == 0) 0xFF9E6D3C.toInt() else 0xFF935F31.toInt()
            c.drawRect(l, t + k * plank, l + tile + 1f, t + (k + 1) * plank + 1f, ink.fill)
            ink.fill.color = 0x55000000
            c.drawRect(l, t + (k + 1) * plank - max(1f, tile * 0.04f), l + tile + 1f, t + (k + 1) * plank, ink.fill)
        }
        val rail = tile * 0.16f
        if (Native.cell(r, col - 1) != 4) drawRail(c, l, t, rail, tile)
        if (Native.cell(r, col + 1) != 4) drawRail(c, l + tile - rail, t, rail, tile)
    }

    private fun drawRail(c: Canvas, x: Float, t: Float, w: Float, tile: Float) {
        ink.fill.color = 0xFF5A3A20.toInt()
        c.drawRect(x, t, x + w, t + tile + 1f, ink.fill)
        ink.fill.color = Pal.INK
        c.drawRect(x, t, x + max(1f, w * 0.18f), t + tile + 1f, ink.fill)
        c.drawRect(x + w - max(1f, w * 0.18f), t, x + w, t + tile + 1f, ink.fill)
        ink.disc(c, x + w / 2f, t + tile * 0.12f, w * 0.72f, 0xFF7A5230.toInt())
        ink.ring(c, x + w / 2f, t + tile * 0.12f, w * 0.72f, max(1f, w * 0.14f), Pal.INK)
    }

    private fun drawPath(c: Canvas, l: Float, t: Float, tile: Float, col: Int, r: Int, rnd: java.util.Random) {
        ink.fill.shader = null
        ink.fill.color = if ((col + r) % 2 == 0) dirtA else dirtB
        c.drawRect(l, t, l + tile + 1f, t + tile + 1f, ink.fill)
        for (k in 0 until 4) {
            val px = l + (0.12f + 0.76f * rnd.nextFloat()) * tile
            val py = t + (0.12f + 0.76f * rnd.nextFloat()) * tile
            ink.fill.color = if (rnd.nextBoolean()) 0xFFB5A062.toInt() else 0xFFE6D6A2.toInt()
            tmp.set(px - tile * 0.05f, py - tile * 0.035f, px + tile * 0.05f, py + tile * 0.035f)
            c.drawOval(tmp, ink.fill)
        }
        // soft edge where the path meets the lawn
        val edge = tile * 0.07f
        ink.fill.color = 0x33000000
        if (Native.cell(r, col - 1) == 0) c.drawRect(l, t, l + edge, t + tile + 1f, ink.fill)
        if (Native.cell(r, col + 1) == 0) c.drawRect(l + tile - edge, t, l + tile + 1f, t + tile + 1f, ink.fill)
    }

    private fun drawPaving(c: Canvas, l: Float, t: Float, tile: Float, col: Int, r: Int, rnd: java.util.Random) {
        ink.fill.shader = null
        ink.fill.color = if ((col + r) % 2 == 0) 0xFF9B9384.toInt() else 0xFF948C7D.toInt()
        c.drawRect(l, t, l + tile + 1f, t + tile + 1f, ink.fill)
        ink.line.strokeWidth = max(1f, tile * 0.04f)
        ink.line.color = 0x44000000
        val h = tile / 2f
        c.drawLine(l, t + h, l + tile, t + h, ink.line)
        val off = if (r % 2 == 0) h else 0f
        c.drawLine(l + off, t, l + off, t + h, ink.line)
        c.drawLine(l + (h - off), t + h, l + (h - off), t + tile, ink.line)
    }

    /** moving ripples; (l, t) = top left corner of the arena on screen */
    fun drawRipples(c: Canvas, l: Float, t: Float, tile: Float, now: Long) {
        ink.line.strokeWidth = max(1.5f, tile * 0.06f)
        for (idx in rivers) {
            val r = idx / 18
            val col = idx % 18
            for (k in 0 until 2) {
                val seed = ((col * 7 + r * 13 + k * 5) % 10) / 10f
                val p = ((now % 3600L) / 3600f + seed) % 1f
                val w = tile * 0.34f
                val x = l + col * tile + p * (tile - w)
                val y = t + r * tile + tile * (0.3f + 0.4f * k) + sin((p * 2f * PI).toFloat()) * tile * 0.03f
                ink.line.color = Pal.alpha(0xFFFFFFFF.toInt(), 0.55f * sin((p * PI).toFloat()))
                c.drawLine(x, y, x + w, y, ink.line)
            }
        }
    }
}
