package fol.royale

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.max
import kotlin.math.min

/** Every colour of the app lives here: warm wood, stone and brass, everything outlined in dark ink. */
object Pal {
    val INK = 0xFF1B130E.toInt()

    val WOOD_D = 0xFF3A2616.toInt()
    val WOOD = 0xFF5C3B22.toInt()
    val WOOD_L = 0xFF7D5433.toInt()

    val STONE_D = 0xFF6F685B.toInt()
    val STONE = 0xFF9C9485.toInt()
    val STONE_L = 0xFFC3BBA9.toInt()

    val PARCH = 0xFFF2E3B8.toInt()
    val PARCH_D = 0xFFCFB57A.toInt()

    val BRASS = 0xFFEDB53C.toInt()
    val BRASS_D = 0xFFB87A1B.toInt()
    val BRASS_L = 0xFFFFDE85.toInt()

    val ALLY = 0xFF2F86E8.toInt()
    val ALLY_D = 0xFF1B57A3.toInt()
    val ALLY_L = 0xFF7DBDFF.toInt()

    val FOE = 0xFFE2483D.toInt()
    val FOE_D = 0xFF992821.toInt()
    val FOE_L = 0xFFFF8F82.toInt()

    val ELIXIR = 0xFFD2328F.toInt()
    val ELIXIR_D = 0xFF7C1458.toInt()
    val ELIXIR_L = 0xFFFF86C8.toInt()

    val GREEN = 0xFF5CAB3F.toInt()
    val GREEN_D = 0xFF356E26.toInt()
    val GREEN_L = 0xFF9BDB6E.toInt()

    val STEEL = 0xFFDCE2EA.toInt()
    val STEEL_D = 0xFF8D97A6.toInt()

    val GRASS_A = 0xFF72B85A.toInt()
    val GRASS_B = 0xFF6AAF53.toInt()
    val GRASS_D = 0xAA3E7733.toInt()
    val GRASS_L = 0xAA9CD47E.toInt()

    fun team(t: Int) = if (t == 0) ALLY else FOE
    fun teamD(t: Int) = if (t == 0) ALLY_D else FOE_D
    fun teamL(t: Int) = if (t == 0) ALLY_L else FOE_L

    fun shift(color: Int, d: Int): Int {
        val a = color ushr 24
        val r = (((color shr 16) and 0xFF) + d).coerceIn(0, 255)
        val g = (((color shr 8) and 0xFF) + d).coerceIn(0, 255)
        val b = ((color and 0xFF) + d).coerceIn(0, 255)
        return (a shl 24) or (r shl 16) or (g shl 8) or b
    }

    fun alpha(color: Int, a: Float): Int = (((color ushr 24) * a.coerceIn(0f, 1f)).toInt() shl 24) or (color and 0xFFFFFF)
}

/** Paints and the small drawing helpers that every screen shares, so the whole app looks like one thing. */
class Ink(val density: Float, font: Typeface? = null) {
    fun dp(v: Float) = v * density

    val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        strokeCap = Paint.Cap.ROUND
    }
    val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = font ?: Typeface.create("sans-serif-black", Typeface.NORMAL)
    }
    val path = Path()
    private val r1 = RectF()
    private val r2 = RectF()
    private val faceR = RectF()

    // ------------------------------------------------------------------ text

    /** text with a dark outline; (x, y) is the middle of the line */
    fun label(
        c: Canvas, s: String, x: Float, y: Float, size: Float, color: Int,
        outline: Int = Pal.INK, align: Paint.Align = Paint.Align.CENTER, a: Float = 1f
    ) {
        text.textSize = size
        text.textAlign = align
        val by = y + size * 0.35f
        if (outline != 0) {
            text.style = Paint.Style.STROKE
            text.strokeWidth = size * 0.2f
            text.strokeJoin = Paint.Join.ROUND
            text.color = Pal.alpha(outline, a)
            c.drawText(s, x, by, text)
        }
        text.style = Paint.Style.FILL
        text.color = Pal.alpha(color, a)
        c.drawText(s, x, by, text)
    }

    // ------------------------------------------------------------------ basic shapes

    fun rrect(c: Canvas, r: RectF, rad: Float, color: Int) {
        fill.shader = null
        fill.color = color
        c.drawRoundRect(r, rad, rad, fill)
    }

    fun outline(c: Canvas, r: RectF, rad: Float, w: Float, color: Int = Pal.INK) {
        line.strokeWidth = w
        line.color = color
        c.drawRoundRect(r, rad, rad, line)
    }

    fun disc(c: Canvas, x: Float, y: Float, r: Float, color: Int) {
        fill.shader = null
        fill.color = color
        c.drawCircle(x, y, r, fill)
    }

    fun ring(c: Canvas, x: Float, y: Float, r: Float, w: Float, color: Int) {
        line.strokeWidth = w
        line.color = color
        c.drawCircle(x, y, r, line)
    }

    fun vgrad(top: Float, bottom: Float, c1: Int, c2: Int) =
        LinearGradient(0f, top, 0f, bottom, c1, c2, Shader.TileMode.CLAMP)

    /** rounded rect with a vertical gradient and an ink outline */
    fun slab(c: Canvas, r: RectF, rad: Float, top: Int, bottom: Int, w: Float = dp(2f)) {
        fill.shader = vgrad(r.top, r.bottom, top, bottom)
        c.drawRoundRect(r, rad, rad, fill)
        fill.shader = null
        outline(c, r, rad, w)
    }

    // ------------------------------------------------------------------ buttons and plates

    /** chunky button with a thick lower edge that sinks when pressed; returns the rect of its face (for the label) */
    fun button(c: Canvas, r: RectF, face: Int, light: Int, edge: Int, pressed: Boolean): RectF {
        val depth = dp(6f)
        val dy = if (pressed) depth * 0.75f else 0f
        val rad = min(r.height() * 0.3f, dp(16f))
        if (!pressed) {
            r1.set(r.left, r.top + dp(4f), r.right, r.bottom + dp(4f))
            rrect(c, r1, rad, 0x55000000)
        }
        r1.set(r.left, r.top + depth, r.right, r.bottom)
        rrect(c, r1, rad, edge)
        outline(c, r1, rad, dp(2.5f))
        faceR.set(r.left, r.top + dy, r.right, r.bottom - depth + dy)
        slab(c, faceR, rad, light, face, dp(2.5f))
        val g = max(dp(2f), faceR.height() * 0.07f)
        r2.set(faceR.left + rad * 0.7f, faceR.top + dp(3.5f), faceR.right - rad * 0.7f, faceR.top + dp(3.5f) + g)
        rrect(c, r2, g, 0x55FFFFFF)
        return faceR
    }

    /** parchment plate (timer, toasts, list rows) */
    fun plate(c: Canvas, r: RectF, rad: Float, face: Int = Pal.PARCH, edge: Int = Pal.PARCH_D) {
        r1.set(r.left, r.top + dp(3f), r.right, r.bottom + dp(3f))
        rrect(c, r1, rad, 0x55000000)
        rrect(c, r, rad, edge)
        r2.set(r.left + dp(2.5f), r.top + dp(2.5f), r.right - dp(2.5f), r.bottom - dp(2.5f))
        rrect(c, r2, max(1f, rad - dp(2f)), face)
        outline(c, r, rad, dp(2.5f))
    }

    /** dark pill with a gradient fill, used for hp and elixir */
    fun pillBar(c: Canvas, r: RectF, frac: Float, top: Int, bottom: Int, back: Int = 0xFF2A1D14.toInt(), border: Float = dp(2f)) {
        val rad = r.height() / 2f
        rrect(c, r, rad, back)
        val f = frac.coerceIn(0f, 1f)
        if (f > 0f) {
            val i = border * 0.75f
            r2.set(r.left + i, r.top + i, r.right - i, r.bottom - i)
            path.reset()
            path.addRoundRect(r2, rad, rad, Path.Direction.CW)
            c.save()
            c.clipPath(path)
            r1.set(r2.left, r2.top, r2.left + r2.width() * f, r2.bottom)
            fill.shader = vgrad(r2.top, r2.bottom, top, bottom)
            c.drawRect(r1, fill)
            fill.shader = null
            fill.color = 0x44FFFFFF
            c.drawRect(r1.left, r1.top, r1.right, r1.top + r2.height() * 0.36f, fill)
            c.restore()
        }
        outline(c, r, rad, border)
    }

    // ------------------------------------------------------------------ icons

    fun dropPath(p: Path, cx: Float, cy: Float, r: Float) {
        p.reset()
        p.moveTo(cx, cy - r * 1.55f)
        p.cubicTo(cx + r * 0.25f, cy - r * 0.95f, cx + r, cy - r * 0.45f, cx + r, cy + r * 0.1f)
        r1.set(cx - r, cy - r * 0.9f, cx + r, cy + r * 1.1f)
        p.arcTo(r1, 0f, 180f)
        p.cubicTo(cx - r, cy - r * 0.45f, cx - r * 0.25f, cy - r * 0.95f, cx, cy - r * 1.55f)
        p.close()
    }

    /** elixir drop with an outline; (cx, cy) is the middle of the round part */
    fun drop(c: Canvas, cx: Float, cy: Float, r: Float, light: Int = Pal.ELIXIR_L, base: Int = Pal.ELIXIR, dark: Int = Pal.ELIXIR_D) {
        dropPath(path, cx, cy, r)
        fill.shader = LinearGradient(cx - r, cy - r, cx + r * 0.8f, cy + r * 1.1f, light, dark, Shader.TileMode.CLAMP)
        c.drawPath(path, fill)
        fill.shader = null
        fill.color = base
        fill.alpha = 90
        c.drawCircle(cx + r * 0.15f, cy + r * 0.3f, r * 0.7f, fill)
        fill.alpha = 255
        line.strokeWidth = max(dp(1.5f), r * 0.17f)
        line.color = Pal.INK
        c.drawPath(path, line)
        r1.set(cx - r * 0.62f, cy - r * 0.2f, cx - r * 0.2f, cy + r * 0.5f)
        fill.color = 0x99FFFFFF.toInt()
        c.drawOval(r1, fill)
    }

    fun crown(c: Canvas, cx: Float, cy: Float, s: Float) {
        path.reset()
        path.moveTo(cx - s, cy + s * 0.6f)
        path.lineTo(cx - s * 1.05f, cy - s * 0.35f)
        path.lineTo(cx - s * 0.5f, cy + s * 0.15f)
        path.lineTo(cx, cy - s * 0.75f)
        path.lineTo(cx + s * 0.5f, cy + s * 0.15f)
        path.lineTo(cx + s * 1.05f, cy - s * 0.35f)
        path.lineTo(cx + s, cy + s * 0.6f)
        path.close()
        fill.shader = vgrad(cy - s * 0.8f, cy + s * 0.6f, Pal.BRASS_L, Pal.BRASS_D)
        c.drawPath(path, fill)
        fill.shader = null
        line.strokeWidth = max(dp(1.5f), s * 0.12f)
        line.color = Pal.INK
        c.drawPath(path, line)
        disc(c, cx, cy + s * 0.2f, s * 0.17f, 0xFFE0463C.toInt())
        disc(c, cx - s * 0.58f, cy + s * 0.32f, s * 0.11f, 0xFF3C8DE8.toInt())
        disc(c, cx + s * 0.58f, cy + s * 0.32f, s * 0.11f, 0xFF3C8DE8.toInt())
        disc(c, cx, cy - s * 0.78f, s * 0.14f, Pal.BRASS_L)
        disc(c, cx - s * 1.05f, cy - s * 0.38f, s * 0.12f, Pal.BRASS_L)
        disc(c, cx + s * 1.05f, cy - s * 0.38f, s * 0.12f, Pal.BRASS_L)
    }

    /** one sword pointing up, drawn around (0, 0) in the current canvas transform; s = blade length */
    private fun sword(c: Canvas, s: Float) {
        val w = s * 0.12f
        path.reset()
        path.moveTo(-w, -s * 0.05f)
        path.lineTo(-w, -s * 0.85f)
        path.lineTo(0f, -s * 1.05f)
        path.lineTo(w, -s * 0.85f)
        path.lineTo(w, -s * 0.05f)
        path.close()
        fill.shader = null
        fill.color = Pal.STEEL
        c.drawPath(path, fill)
        line.strokeWidth = max(dp(1.5f), s * 0.07f)
        line.color = Pal.INK
        c.drawPath(path, line)
        line.strokeWidth = max(1f, s * 0.03f)
        line.color = Pal.STEEL_D
        c.drawLine(0f, -s * 0.1f, 0f, -s * 0.8f, line)
        r1.set(-s * 0.3f, -s * 0.05f, s * 0.3f, s * 0.05f)
        rrect(c, r1, s * 0.04f, Pal.BRASS)
        outline(c, r1, s * 0.04f, max(dp(1.5f), s * 0.06f))
        r1.set(-w * 0.8f, s * 0.05f, w * 0.8f, s * 0.32f)
        rrect(c, r1, s * 0.04f, Pal.WOOD_L)
        outline(c, r1, s * 0.04f, max(dp(1.2f), s * 0.05f))
        disc(c, 0f, s * 0.36f, s * 0.08f, Pal.BRASS)
        ring(c, 0f, s * 0.36f, s * 0.08f, max(dp(1.2f), s * 0.05f), Pal.INK)
    }

    fun swords(c: Canvas, cx: Float, cy: Float, s: Float) {
        c.save()
        c.translate(cx, cy)
        c.rotate(-38f)
        sword(c, s)
        c.restore()
        c.save()
        c.translate(cx, cy)
        c.rotate(38f)
        sword(c, s)
        c.restore()
    }

    /** banner with two folded tails (tails = false: just the band, the menus use it so no dark stripes hang at the screen edges) */
    fun ribbon(c: Canvas, cx: Float, cy: Float, w: Float, h: Float, base: Int, dark: Int, light: Int, tails: Boolean = true) {
        val t = h * 0.6f
        val drop = h * 0.2f
        for (side in (if (tails) intArrayOf(-1, 1) else intArrayOf())) {
            val sx = side.toFloat()
            val ex = cx + sx * (w / 2f)
            path.reset()
            path.moveTo(ex + sx * t * 0.2f, cy - h / 2f + drop)
            path.lineTo(ex + sx * t, cy - h / 2f + drop)
            path.lineTo(ex + sx * (t - h * 0.3f), cy + drop)
            path.lineTo(ex + sx * t, cy + h / 2f + drop)
            path.lineTo(ex + sx * t * 0.2f, cy + h / 2f + drop)
            path.close()
            fill.shader = null
            fill.color = dark
            c.drawPath(path, fill)
            line.strokeWidth = dp(2.5f)
            line.color = Pal.INK
            c.drawPath(path, line)
        }
        r1.set(cx - w / 2f, cy - h / 2f, cx + w / 2f, cy + h / 2f)
        slab(c, r1, h * 0.12f, light, base, dp(2.5f))
        r2.set(r1.left + dp(5f), r1.top + dp(4f), r1.right - dp(5f), r1.top + dp(4f) + max(dp(2f), h * 0.06f))
        rrect(c, r2, dp(2f), 0x44FFFFFF)
    }

    // ------------------------------------------------------------------ textures (made once, not per frame)

    fun woodBitmap(w: Int, h: Int, seed: Long, plank: Float): Bitmap {
        val bmp = Bitmap.createBitmap(max(1, w), max(1, h), Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val rnd = java.util.Random(seed)
        val ph = plank
        var y = 0f
        while (y < h) {
            fill.shader = null
            fill.color = Pal.shift(Pal.WOOD, rnd.nextInt(26) - 13)
            c.drawRect(0f, y, w.toFloat(), min(y + ph, h.toFloat()), fill)
            for (k in 0 until 9) {
                val gy = y + rnd.nextFloat() * ph
                val gx = rnd.nextFloat() * w
                val gl = dp(40f) + rnd.nextFloat() * dp(170f)
                line.strokeWidth = dp(1f)
                line.color = if (rnd.nextBoolean()) 0x26000000 else 0x14FFFFFF
                c.drawLine(gx, gy, gx + gl, gy + (rnd.nextFloat() - 0.5f) * dp(3f), line)
            }
            if (rnd.nextInt(3) == 0) {
                val kx = rnd.nextFloat() * w
                val ky = y + ph * (0.3f + 0.4f * rnd.nextFloat())
                line.strokeWidth = dp(1f)
                line.color = 0x30000000
                r1.set(kx - dp(7f), ky - dp(3.5f), kx + dp(7f), ky + dp(3.5f))
                c.drawOval(r1, line)
                r1.inset(dp(3f), dp(1.5f))
                c.drawOval(r1, line)
            }
            fill.color = 0x70000000
            c.drawRect(0f, y + ph - dp(1.8f), w.toFloat(), min(y + ph, h.toFloat()), fill)
            fill.color = 0x1AFFFFFF
            c.drawRect(0f, y, w.toFloat(), y + dp(1.5f), fill)
            y += ph
        }
        return bmp
    }

    /** darkens the corners of the whole screen */
    fun vignette(c: Canvas, w: Float, h: Float, strength: Int) {
        fill.shader = RadialGradient(
            w / 2f, h * 0.45f, max(w, h) * 0.75f,
            intArrayOf(0x00000000, 0x00000000, strength shl 24),
            floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP
        )
        c.drawRect(0f, 0f, w, h, fill)
        fill.shader = null
    }

    /** one cell of grass: two close tones like a mown lawn, a few blades, rarely a flower */
    fun grassCell(c: Canvas, l: Float, t: Float, cell: Float, col: Int, row: Int, rnd: java.util.Random) {
        fill.shader = null
        fill.color = if ((col + row) % 2 == 0) Pal.GRASS_A else Pal.GRASS_B
        c.drawRect(l, t, l + cell + 1f, t + cell + 1f, fill)
        line.strokeWidth = max(1f, cell * 0.05f)
        for (k in 0 until 3) {
            val bx = l + rnd.nextFloat() * cell
            val by = t + (0.25f + 0.65f * rnd.nextFloat()) * cell
            line.color = if (rnd.nextInt(3) == 0) Pal.GRASS_L else Pal.GRASS_D
            val h = cell * (0.1f + 0.1f * rnd.nextFloat())
            c.drawLine(bx, by, bx - h * 0.45f, by - h, line)
            c.drawLine(bx, by, bx + h * 0.45f, by - h, line)
        }
        if (rnd.nextInt(30) == 0) {
            val fx = l + (0.2f + 0.6f * rnd.nextFloat()) * cell
            val fy = t + (0.2f + 0.6f * rnd.nextFloat()) * cell
            val pet = if (rnd.nextBoolean()) 0xFFFFFFFF.toInt() else 0xFFFFE066.toInt()
            for (k in 0 until 4) {
                val a = k * 1.5708f
                disc(c, fx + kotlin.math.cos(a) * cell * 0.05f, fy + kotlin.math.sin(a) * cell * 0.05f, cell * 0.04f, pet)
            }
            disc(c, fx, fy, cell * 0.035f, 0xFFE8A317.toInt())
        }
    }
}
